import AppKit
import PDFKit

enum LinkEditing {
    static let unspecified = CGPoint(x: kPDFDestinationUnspecifiedValue, y: kPDFDestinationUnspecifiedValue)

    static func make(_ bounds: CGRect, pasteboard: NSPasteboard) -> PDFAnnotation {
        let link = PDFAnnotation(bounds: bounds, forType: .link, withProperties: nil)
        link.setValue(4, forAnnotationKey: .flags)
        let border = PDFBorder()
        border.style = .solid
        border.lineWidth = 0
        link.border = border
        let defaults = UserDefaults.standard
        let pasted = pasteboard.string(forType: .string).flatMap(URL.init(string:))
            .flatMap { ["http", "https"].contains($0.scheme) ? $0 : nil }
        if let url = pasted ?? (defaults.integer(forKey: EditSettings.linkType) == 2 ? URL(string: "https://") : nil) {
            link.action = PDFActionURL(url: url)
        }
        return link
    }
}

@MainActor
final class LinkTool: PageTool {
    private enum Gesture {
        case area(start: CGPoint, end: CGPoint)
        case text
        case frame(FrameDrag)
    }

    unowned let session: EditSession
    private(set) var selected: PDFAnnotation?
    private(set) var selectedIndex = 0
    private(set) var picking = false
    var pasteboard = NSPasteboard.general
    private let text = TextSelectTool()
    private var gesture: Gesture?
    private var gesturePage = 0

    init(session: EditSession) {
        self.session = session
    }

    var cursor: NSCursor {
        .crosshair
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        gesturePage = hit.index
        if picking {
            picking = false
            _setAction(PDFActionGoTo(destination: PDFDestination(page: hit.page, at: hit.point)), type: 1)
            return
        }
        if let selected, selected.page == hit.page, let handle = FrameHandle.at(hit.point, around: selected.bounds, zoom: hit.zoom) {
            gesture = .frame(FrameDrag(selected.bounds, start: hit.point, handle: handle))
            return
        }
        if let link = hit.page.annotations.last(where: { $0.type == "Link" && $0.bounds.insetBy(dx: -2, dy: -2).contains(hit.point) }) {
            select(link, on: hit.index)
            gesture = .frame(FrameDrag(link.bounds, start: hit.point))
            return
        }
        deselect()
        if EditSession.isText(at: hit) {
            gesture = .text
            text.begin(hit, editor: editor)
        } else {
            gesture = .area(start: hit.point, end: hit.point)
        }
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {
        switch gesture {
        case let .area(start, _) where hit.index == gesturePage:
            gesture = .area(start: start, end: hit.point)
        case .text:
            text.drag(hit, editor: editor)
        case let .frame(drag):
            selected?.bounds = drag.frame(at: hit.point)
        default:
            return
        }
        editor.redraw(page: gesturePage)
    }

    func end(_ hit: PageHit, editor: DocumentEditor) {
        defer {
            gesture = nil
            editor.redraw(page: gesturePage)
        }
        switch gesture {
        case let .area(start, end):
            let rect = CGRect(corners: start, end)
            if rect.width >= 3, rect.height >= 3 { create(rect, on: gesturePage) }
        case .text:
            text.end(hit, editor: editor)
            guard let selection = text.selection, let page = selection.pages.first else { return }
            let rect = selection.selectionsByLine().reduce(CGRect.null) { $0.union($1.bounds(for: page)) }
            text.deactivate(editor: editor)
            if !rect.isNull { create(rect, on: editor.document.index(for: page)) }
        case let .frame(drag):
            let original = drag.original
            guard let link = selected, link.bounds != original else { return }
            let final = link.bounds
            editor.perform(
                drag.name,
                on: selectedIndex,
                change: { _ in link.bounds = final },
                revert: { _ in link.bounds = original }
            )
        case nil:
            break
        }
    }

    func key(_ event: NSEvent, editor: DocumentEditor) -> Bool {
        switch event.keyCode {
        case 51, 117:
            delete()
        case 53:
            picking = false
            deselect()
        default:
            return false
        }
        return true
    }

    func deactivate(editor: DocumentEditor) {
        picking = false
        deselect()
        text.deactivate(editor: editor)
    }

    func draw(on page: PDFPage, zoom: CGFloat, in context: CGContext) {
        text.draw(on: page, zoom: zoom, in: context)
        let links = page.annotations.filter { $0.type == "Link" && $0 !== selected }.map(\.bounds)
        EditSession.outline(links, zoom: zoom, alpha: 0.6, in: context)
        if case let .area(start, end) = gesture, session.editor.document.index(for: page) == gesturePage {
            EditSession.outline([CGRect(corners: start, end)], zoom: zoom, in: context)
        }
        if let selected, selected.page == page {
            FrameHandle.draw(around: selected.bounds, zoom: zoom, in: context)
        }
    }

    func create(_ rect: CGRect, on index: Int) {
        guard let page = session.editor.document.page(at: index) else { return }
        let link = LinkEditing.make(rect, pasteboard: pasteboard)
        session.editor.perform(
            String(localized: "Add Link"),
            on: index,
            change: { _ in page.addAnnotation(link) },
            revert: { _ in page.removeAnnotation(link) }
        )
        select(link, on: index)
    }

    func select(_ link: PDFAnnotation, on index: Int) {
        let previous = selectedIndex
        selected = link
        selectedIndex = index
        session.editor.redraw(page: previous)
        session.editor.redraw(page: index)
        session.changed()
    }

    func deselect() {
        guard selected != nil else { return }
        selected = nil
        session.editor.redraw(page: selectedIndex)
        session.changed()
    }

    func delete() {
        guard let link = selected, let page = link.page else { return }
        let index = selectedIndex
        deselect()
        session.editor.perform(
            String(localized: "Delete"),
            on: index,
            change: { _ in page.removeAnnotation(link) },
            revert: { _ in page.addAnnotation(link) }
        )
    }

    var url: String? {
        (selected?.action as? PDFActionURL)?.url?.absoluteString
    }

    var target: Int? {
        (selected?.action as? PDFActionGoTo).flatMap(\.destination.page).map { session.editor.document.index(for: $0) }
    }

    func link(to url: String) {
        guard let value = URL(string: url.trimmingCharacters(in: .whitespaces)) else { return NSSound.beep() }
        _setAction(PDFActionURL(url: value), type: 2)
    }

    func link(toPage index: Int) {
        guard let page = session.editor.document.page(at: index) else { return NSSound.beep() }
        _setAction(PDFActionGoTo(destination: PDFDestination(page: page, at: LinkEditing.unspecified)), type: 1)
    }

    func pickDestination() {
        picking = selected != nil
        session.changed()
    }

    private func _setAction(_ action: PDFAction, type: Int) {
        UserDefaults.standard.set(type, forKey: EditSettings.linkType)
        guard let link = selected else { return }
        let old = link.action
        session.editor.perform(
            String(localized: "Edit Link"),
            on: selectedIndex,
            change: { _ in link.action = action },
            revert: { _ in link.action = old }
        )
        session.changed()
    }
}
