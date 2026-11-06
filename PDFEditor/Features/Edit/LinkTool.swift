import PDFKit

enum LinkEditing {
    @MainActor
    static func make(_ rect: CGRect, lines: [CGRect] = [], in doc: Doc) -> Annot {
        let link = Annot.make("Link", rect: rect, in: doc)
        link["Border"] = .array([.int(0), .int(0), .int(0)])
        if lines.count > 1 { link.quads = lines.map(Quad.init) }
        let pasted = Clipboard.general.link.flatMap(URL.init(string:))
            .flatMap { ["http", "https"].contains($0.scheme) ? $0.absoluteString : nil }
        if let pasted { link["A"] = uri(pasted) }
        return link
    }

    static func uri(_ url: String) -> PDFValue {
        .dict(["S": .name("URI"), "URI": .string(Data(url.utf8))])
    }

    static func goTo(_ destination: PDFValue) -> PDFValue {
        .dict(["S": .name("GoTo"), "D": destination])
    }
}

@MainActor
final class LinkTool: PageTool {
    private enum Gesture {
        case area(start: CGPoint, end: CGPoint)
        case text
        case frame(FrameDrag, AnnotationShape)
    }

    unowned let session: EditSession
    private(set) var selected: Annot?
    private(set) var selectedIndex = 0
    private(set) var picking = false
    private let text = TextSelectTool()
    private var gesture: Gesture?
    private var gesturePage = 0

    init(session: EditSession) {
        self.session = session
    }

    var cursor: Cursor {
        .crosshair
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        gesturePage = hit.index
        if picking {
            picking = false
            _setAction(LinkEditing.goTo(editor.doc.destination(page: hit.index, point: hit.point)), type: 1)
            return
        }
        if let selected, selected.page == hit.page, let handle = FrameHandle.at(hit.point, around: selected.rect, zoom: hit.zoom) {
            gesture = .frame(FrameDrag(selected.rect, start: hit.point, handle: handle), AnnotationShape(selected))
            editor.begin()
            return
        }
        if let link = hit.annotation(where: { $0.subtype == "Link" }) {
            select(link, on: hit.index)
            gesture = .frame(FrameDrag(link.rect, start: hit.point), AnnotationShape(link))
            editor.begin()
            return
        }
        deselect()
        if session.isText(at: hit) {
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
        case let .frame(drag, shape):
            if let selected { shape.apply(to: selected, bounds: drag.frame(at: hit.point)) }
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
            guard let selection = text.selection, let index = selection.indices.min() else { return }
            let lines = selection.lineRects(at: index)
            let rect = lines.reduce(CGRect.null) { $0.union($1) }
            text.deactivate(editor: editor)
            if !rect.isNull { create(rect, lines: lines, on: index) }
        case let .frame(drag, _):
            if selected?.rect != drag.original { editor.commit(drag.name) } else { editor.cancel() }
        case nil:
            break
        }
    }

    func command(_ key: KeyCommand, editor: DocumentEditor) -> Bool {
        switch key {
        case .deleteBackward, .deleteForward:
            delete()
        case .cancel:
            picking = false
            deselect()
        default:
            return false
        }
        return true
    }

    func deactivate(editor: DocumentEditor) {
        if case .frame = gesture { editor.cancel() }
        gesture = nil
        picking = false
        deselect()
        text.deactivate(editor: editor)
    }

    func draws(_ layer: ToolLayer, on page: Page) -> Bool {
        switch layer {
        case .under:
            return false
        case .marks:
            return text.draws(.marks, on: page)
        case .decor:
            let area = if case .area = gesture { page.index == gesturePage } else { false }
            return area || page.annots.contains { $0.subtype == "Link" } || selected?.page == page
        }
    }

    func drawMarks(on page: Page, zoom: CGFloat, active: Bool, in context: CGContext) {
        text.drawMarks(on: page, zoom: zoom, active: active, in: context)
    }

    func draw(on page: Page, zoom: CGFloat, in context: CGContext) {
        let links = page.annots.filter { $0.subtype == "Link" && $0 != selected }.map(\.rect)
        EditSession.outline(links, zoom: zoom, alpha: 0.6, in: context)
        if case let .area(start, end) = gesture, page.index == gesturePage {
            EditSession.outline([CGRect(corners: start, end)], zoom: zoom, in: context)
        }
        if let selected, selected.page == page {
            FrameHandle.draw(around: selected.rect, zoom: zoom, in: context)
        }
    }

    func create(_ rect: CGRect, lines: [CGRect] = [], on index: Int) {
        guard let page = session.editor.doc.page(at: index) else { return }
        let link = LinkEditing.make(rect, lines: lines, in: session.editor.doc)
        session.editor.add([link], to: page, name: String(localized: "Add Link"))
        select(link, on: index)
    }

    func select(_ link: Annot, on index: Int) {
        let previous = selectedIndex
        selected = link
        selectedIndex = index
        session.editor.preview(page: previous)
        session.editor.preview(page: index)
        session.changed()
    }

    func deselect() {
        guard selected != nil else { return }
        selected = nil
        session.editor.preview(page: selectedIndex)
        session.changed()
    }

    func delete() {
        guard let link = selected else { return }
        deselect()
        session.editor.remove([link], name: String(localized: "Delete"))
    }

    var url: String? {
        guard let selected else { return nil }
        let action = selected.dict["A"], store = selected.store
        guard store.lookup(action, "S").name == "URI", let raw = store.lookup(action, "URI").data else { return nil }
        return String(decoding: raw, as: UTF8.self)
    }

    var target: Int? {
        guard let selected else { return nil }
        let action = selected.dict["A"], store = selected.store
        let goTo = store.lookup(action, "S").name == "GoTo" ? store.lookup(action, "D") : nil
        return selected.doc.destination(goTo ?? selected.dict["Dest"])?.page
    }

    func link(to url: String) {
        guard let value = URL(string: url.trimmingCharacters(in: .whitespaces)) else { return Platform.beep() }
        _setAction(LinkEditing.uri(value.absoluteString), type: 2)
    }

    func link(toPage index: Int) {
        guard session.editor.doc.pages.indices.contains(index) else { return Platform.beep() }
        _setAction(LinkEditing.goTo(session.editor.doc.destination(page: index, point: nil)), type: 1)
    }

    func pickDestination() {
        picking = selected != nil
        session.changed()
    }

    private func _setAction(_ action: PDFValue, type: Int) {
        UserDefaults.standard.set(type, forKey: EditSettings.linkType)
        guard let link = selected else { return }
        session.editor.perform(String(localized: "Edit Link")) {
            link["A"] = action
            link["Dest"] = nil
        }
        session.changed()
    }
}
