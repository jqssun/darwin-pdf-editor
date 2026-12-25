import PDFKit
import SwiftUI

enum LinkEditing {
    static let typeKey = "PDFEditor.annotations.linkType"

    @MainActor
    static func make(_ rect: CGRect, lines: [CGRect] = [], in doc: Doc) -> Annot {
        let link = Annot.make("Link", rect: rect, in: doc)
        link["Border"] = .array([.int(0), .int(0), .int(0)])
        if lines.count > 1 { link.quads = lines.map { Quad($0) } }
        return link
    }

    @MainActor
    static var pasted: String? {
        Clipboard.general.link.flatMap(URL.init(string:)).flatMap { ["http", "https"].contains($0.scheme) ? $0.absoluteString : nil }
    }

    static func uri(_ url: String) -> PDFValue {
        .dict(["S": .name("URI"), "URI": .string(Data(url.utf8))])
    }

    static func goTo(_ destination: PDFValue) -> PDFValue {
        .dict(["S": .name("GoTo"), "D": destination])
    }
}

@MainActor
final class LinkTool: ObservableObject, AnnotatingTool {
    private enum Gesture {
        case area(start: CGPoint, end: CGPoint)
        case text
        case frame(FrameDrag, AnnotationShape)
    }

    private(set) var selected: Annot?
    private(set) var selectedIndex = 0
    private(set) var picking = false
    private let text = TextSelectTool()
    private var gesture: Gesture?
    private var gesturePage = 0

    var button: AnnotationsTool {
        .link
    }

    var params: ToolKind? {
        nil
    }

    var cursor: Cursor {
        .crosshair
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        gesturePage = hit.index
        if picking {
            picking = false
            _setAction(LinkEditing.goTo(editor.doc.destination(page: hit.index, point: hit.point)), type: 1, editor: editor)
            return
        }
        if let selected, selected.page == hit.page, let handle = FrameHandle.at(hit.point, around: selected.rect, zoom: hit.zoom) {
            gesture = .frame(FrameDrag(selected.rect, start: hit.point, handle: handle), AnnotationShape(selected))
            editor.begin()
            return
        }
        if let link = hit.annotation(where: { $0.subtype == "Link" }) {
            select(link, on: hit.index, editor: editor)
            gesture = .frame(FrameDrag(link.rect, start: hit.point), AnnotationShape(link))
            editor.begin()
            return
        }
        deselect(editor: editor)
        if editor.isText(at: hit) {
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
            if rect.width >= 3, rect.height >= 3 { create(rect, on: gesturePage, editor: editor) }
        case .text:
            text.end(hit, editor: editor)
            guard let selection = text.selection, let index = selection.indices.min() else { return }
            let lines = selection.lineRects(at: index)
            let rect = lines.reduce(CGRect.null) { $0.union($1) }
            text.deactivate(editor: editor)
            if !rect.isNull { create(rect, lines: lines, on: index, editor: editor) }
        case let .frame(drag, _):
            if selected?.rect != drag.original { editor.commit(drag.name) } else { editor.cancel() }
        case nil:
            break
        }
    }

    func command(_ key: KeyCommand, editor: DocumentEditor) -> Bool {
        switch key {
        case .deleteBackward, .deleteForward:
            delete(editor: editor)
        case .cancel:
            picking = false
            deselect(editor: editor)
        default:
            return false
        }
        return true
    }

    func deactivate(editor: DocumentEditor) {
        if case .frame = gesture { editor.cancel() }
        gesture = nil
        picking = false
        deselect(editor: editor)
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
        FrameHandle.outline(links, zoom: zoom, alpha: 0.6, in: context)
        if case let .area(start, end) = gesture, page.index == gesturePage {
            FrameHandle.outline([CGRect(corners: start, end)], zoom: zoom, in: context)
        }
        if let selected, selected.page == page {
            FrameHandle.draw(around: selected.rect, zoom: zoom, in: context)
        }
    }

    func create(_ rect: CGRect, lines: [CGRect] = [], on index: Int, editor: DocumentEditor) {
        guard let page = editor.doc.page(at: index) else { return }
        let link = LinkEditing.make(rect, lines: lines, in: editor.doc)
        if let pasted = LinkEditing.pasted { link["A"] = LinkEditing.uri(pasted) }
        editor.add([link], to: page, name: String(localized: "Add Link"))
        select(link, on: index, editor: editor)
    }

    func select(_ link: Annot, on index: Int, editor: DocumentEditor) {
        let previous = selectedIndex
        selected = link
        selectedIndex = index
        editor.preview(page: previous)
        editor.preview(page: index)
        objectWillChange.send()
    }

    func deselect(editor: DocumentEditor) {
        guard selected != nil else { return }
        selected = nil
        editor.preview(page: selectedIndex)
        objectWillChange.send()
    }

    func delete(editor: DocumentEditor) {
        guard let link = selected else { return }
        deselect(editor: editor)
        editor.remove([link], name: String(localized: "Delete"))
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

    func link(to url: String, editor: DocumentEditor) {
        guard let value = URL(string: url.trimmingCharacters(in: .whitespaces)) else { return Platform.beep() }
        _setAction(LinkEditing.uri(value.absoluteString), type: 2, editor: editor)
    }

    func link(toPage index: Int, editor: DocumentEditor) {
        guard editor.doc.pages.indices.contains(index) else { return Platform.beep() }
        _setAction(LinkEditing.goTo(editor.doc.destination(page: index, point: nil)), type: 1, editor: editor)
    }

    func pickDestination() {
        picking = selected != nil
        objectWillChange.send()
    }

    private func _setAction(_ action: PDFValue, type: Int, editor: DocumentEditor) {
        UserDefaults.standard.set(type, forKey: LinkEditing.typeKey)
        guard let link = selected else { return }
        editor.perform(String(localized: "Edit Link")) {
            link["A"] = action
            link["Dest"] = nil
        }
        objectWillChange.send()
    }
}

struct LinkControls: View {
    @ObservedObject var tool: LinkTool
    let editor: DocumentEditor

    var body: some View {
        if tool.selected == nil {
            Text("Select an area or text on a page for a link to be inserted.")
                .foregroundStyle(.secondary)
        } else {
            LinkForm(tool: tool, editor: editor).id(tool.selected)
        }
    }
}

private struct LinkForm: View {
    @ObservedObject var tool: LinkTool
    let editor: DocumentEditor
    @State private var web: Bool
    @State private var url: String
    @State private var page: Int

    init(tool: LinkTool, editor: DocumentEditor) {
        self.tool = tool
        self.editor = editor
        _web = State(initialValue: tool
            .target == nil && (tool.url != nil || UserDefaults.standard.integer(forKey: LinkEditing.typeKey) == 2))
        _url = State(initialValue: tool.url ?? "https://")
        _page = State(initialValue: (tool.target ?? 0) + 1)
    }

    var body: some View {
        SegmentedPicker("Link to", selection: $web) {
            Text("Page").tag(false)
            Text("Web").tag(true)
        }
        if web {
            FormTextField("Web URL", text: $url)
                .onSubmit { tool.link(to: url, editor: editor) }
        } else {
            NumberField("Landing Page", value: Binding(get: { page }, set: {
                page = $0
                tool.link(toPage: $0 - 1, editor: editor)
            }), in: 1 ... max(editor.doc.pageCount, 1))
            Button(tool.picking ? "Select destination area" : "Select Destination") { tool.pickDestination() }
                .help("Navigate through the PDF for the target page and select the destination area.")
            Text(_summary).foregroundStyle(.secondary)
        }
        Button { tool.delete(editor: editor) } label: { Label("Delete", systemImage: "trash") }
    }

    private var _summary: String {
        if let target = tool.target { return String(localized: "to Page \(target + 1)") }
        if let url = tool.url { return String(localized: "to \(url)") }
        return String(localized: "No Destination")
    }
}
