import Combine
import PDFKit

@MainActor
protocol EditorState: AnyObject {
    init(editor: DocumentEditor)
}

protocol EditorSession: EditorState {
    associatedtype Tool: CaseIterable & Equatable
    static var mode: EditorMode { get }
    var editor: DocumentEditor { get }
    var tool: Tool? { get }
    func page(_ tool: Tool) -> PageTool?
    func select(_ tool: Tool)
}

extension EditorSession {
    var tool: Tool? {
        Tool.allCases.first { page($0) === editor.tool }
    }

    func select(_ tool: Tool) {
        if let page = page(tool) { editor.use(page, in: Self.mode) }
    }

    func toggle(_ tool: Tool) {
        if self.tool == tool {
            editor.use(editor.pointer)
        } else {
            select(tool)
        }
    }
}

@MainActor
final class DocumentEditor: ObservableObject {
    let doc: Doc
    let undoManager: UndoManager
    let renderer = AppearanceRenderer()
    let pageChanged = PassthroughSubject<Int, Never>()
    let contentChanged = PassthroughSubject<Void, Never>()
    let navigation = PassthroughSubject<Int, Never>()
    let selectTool = TextSelectTool()
    let pointer: PointerTool
    private(set) lazy var marquee = MarqueeTool(editor: self)
    let formFiller: FormFiller
    let search = DocumentSearch()
    let links = TextLinks()
    weak var host: PageHosting?
    weak var model: ReaderModel?
    let pendingChanged = PassthroughSubject<Bool, Never>()
    var pending: [String: @MainActor () -> Void] = [:] {
        didSet { if pending.isEmpty != oldValue.isEmpty { pendingChanged.send(!pending.isEmpty) } }
    }
    @Published private(set) var tool: PageTool
    @Published private(set) var mode = EditorMode.annotations
    @Published private(set) var showsTools = true
    private var mirror: PDFDocument?
    private var summaries: [Int: String] = [:]
    private var sessions: [ObjectIdentifier: any EditorState] = [:]
    private var live = false

    init(doc: Doc, undoManager: UndoManager) {
        self.doc = doc
        self.undoManager = undoManager
        pointer = PointerTool(text: selectTool)
        tool = pointer
        formFiller = FormFiller(doc: doc)
        search.editor = self
    }

    var store: PDFStore {
        doc.store
    }

    var activeUndo: UndoManager {
        tool.undo ?? undoManager
    }

    func session<S: EditorState>(_ type: S.Type) -> S {
        if let found = sessions[ObjectIdentifier(type)] as? S { return found }
        let made = S(editor: self)
        sessions[ObjectIdentifier(type)] = made
        return made
    }

    func choose(_ next: EditorMode) {
        mode = next
        _showTools(true)
    }

    func show(_ next: EditorMode) {
        if mode != next || !showsTools { choose(next) }
    }

    func toggleTools() {
        _showTools(!showsTools)
    }

    func toggleMarquee() {
        use(tool === marquee ? pointer : marquee)
    }

    func use(_ next: PageTool, in mode: EditorMode) {
        show(mode)
        use(next)
    }

    func use(_ next: PageTool) {
        guard next !== tool else { return }
        tool.deactivate(editor: self)
        if next !== pointer { pointer.deselect(editor: self) }
        tool = next
    }

    var pointing: Bool {
        tool === pointer || tool is PointerBacked
    }

    func select(_ annots: [Annot]) {
        use(pointer)
        pick(annots)
    }

    func pick(_ annots: [Annot]) {
        if let index = annots.first?.page?.index { pointer.select(annots, on: index, editor: self) }
    }

    var picked: Bool {
        !pointing && !pointer.selection.isEmpty
    }

    func press(_ hit: PageHit) {
        if picked { pointer.deselect(editor: self) }
        tool.begin(hit, editor: self)
    }

    func runner(_ command: PageCommand) -> PageTool? {
        let tools: [PageTool] = picked ? [pointer, tool] : [tool]
        return tools.first { $0.can(command, editor: self) }
    }

    var text: PDFDocument {
        if let mirror { return mirror }
        let made = PDFDocument(data: store.data()) ?? PDFDocument()
        made.unlock(withPassword: doc.password)
        mirror = made
        return made
    }

    func textPage(at index: Int) -> PDFPage? {
        text.page(at: index)
    }

    func markedText(_ annot: Annot) -> String? {
        guard let index = annot.page?.index, let page = textPage(at: index) else { return nil }
        let rects = annot.quads.map(\.bounds)
        let text = (rects.isEmpty ? [annot.rect] : rects)
            .compactMap { page.selection(for: $0)?.string?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return text.isEmpty ? nil : text
    }

    func summary(page index: Int) -> String {
        if let found = summaries[index] { return found }
        let text = (textPage(at: index)?.string ?? "") as NSString
        let out = NSMutableString()
        var count = 0
        text.enumerateSubstrings(in: NSRange(location: 0, length: text.length), options: .bySentences) { sentence, _, _, stop in
            count += 1
            stop.pointee = ObjCBool(count > 4096)
            guard out.length < 128, let sentence else { return stop.pointee = true }
            if out.length > 0 { out.append("\u{2026}") }
            let trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines) as NSString
            if out.length + trimmed.length > 128 {
                out.append(trimmed.substring(to: 128 - out.length) + "\u{2026}")
            } else {
                out.append(trimmed as String)
            }
        }
        let made = text.length > 0 ? out as String : String(localized: "No Content")
        summaries[index] = made
        return made
    }

    func follow(_ link: Annot) {
        if let action = link.dict["A"] {
            run(action)
        } else if let target = doc.destination(link.dict["Dest"]) {
            navigation.send(target.page)
        }
    }

    func run(_ action: PDFValue) {
        let info = store.dict(action)
        switch store.resolve(info["S"]).name {
        case "URI":
            if let raw = store.resolve(info["URI"]).data, let url = URL(string: String(decoding: raw, as: UTF8.self)) {
                Platform.open(url)
            }
        case "GoTo":
            if let target = doc.destination(info["D"]) { navigation.send(target.page) }
        case "Named":
            let current = host?.visibleCenter?.index ?? 0
            let next: Int? = switch store.resolve(info["N"]).name {
            case "NextPage": current + 1
            case "PrevPage": current - 1
            case "FirstPage": 0
            case "LastPage": doc.pageCount - 1
            default: nil
            }
            if let next, doc.pages.indices.contains(next) { navigation.send(next) }
        default:
            break
        }
    }

    @discardableResult
    func perform<T>(_ name: String, _ body: () throws -> T) rethrows -> T {
        guard !store.isRecording else { return try body() }
        store.begin()
        let result: T
        do {
            result = try body()
        } catch {
            store.apply(store.end())
            throw error
        }
        _finish(name)
        return result
    }

    func begin() {
        guard !store.isRecording else { return }
        store.begin()
        live = true
    }

    func commit(_ name: String) {
        guard live else { return }
        live = false
        _finish(name)
    }

    func cancel() {
        guard live else { return }
        live = false
        let diff = store.end()
        _changed(previous: store.apply(diff))
    }

    var dirty: Set<Int> {
        live ? store.touched : []
    }

    func group(_ name: String, _ body: () -> Void) {
        undoManager.beginUndoGrouping()
        body()
        undoManager.setActionName(name)
        undoManager.endUndoGrouping()
    }

    func add(_ annots: [Annot], to page: Page, name: String) {
        replace([], with: annots, on: page, name: name)
    }

    func remove(_ annots: [Annot], name: String) {
        perform(name) {
            for (page, list) in Dictionary(grouping: annots, by: \.page) {
                page?.delete(list)
            }
        }
    }

    func replace(_ old: [Annot], with new: [Annot], on page: Page, name: String) {
        perform(name) {
            if let target = new.first { page.retarget(Set(old.map(\.num))) { _ in target } }
            page.delete(old)
            for annot in new {
                page.insert(annot)
                if let popup = annot.popup { page.insert(popup) }
            }
        }
    }

    func setBookmarks(_ pages: IndexSet, name: String = "") {
        guard doc.canBookmark else { return }
        perform(name) { doc.bookmarks = pages }
    }

    func commitPending() {
        pending.values.forEach { $0() }
    }

    func close() {
        _dropText()
        renderer.reset()
    }

    func redraw(page: Int) {
        host?.redraw(page: page)
    }

    func preview(page: Int, rect: CGRect? = nil) {
        host?.preview(page: page, rect: rect)
    }

    private func _showTools(_ shows: Bool) {
        showsTools = shows
        use(pointer)
        pointer.prune(editor: self)
    }

    private func _finish(_ name: String) {
        _refresh(store.touched)
        let diff = store.end()
        guard !diff.isEmpty else { return }
        _register(diff, name: name)
        _changed(previous: diff)
    }

    private func _dropText() {
        mirror = nil
        summaries = [:]
        links.reset()
    }

    private func _register(_ diff: PDFStore.Diff, name: String) {
        let grouped = !undoManager.isUndoing && !undoManager.isRedoing
        if grouped { undoManager.beginUndoGrouping() }
        undoManager.registerUndo(withTarget: self) { editor in
            let inverse = editor.store.apply(diff)
            editor._register(inverse, name: name)
            editor._changed(previous: inverse)
        }
        undoManager.setActionName(name)
        if grouped { undoManager.endUndoGrouping() }
    }

    private func _refresh(_ touched: Set<Int>) {
        let ignored: Set = ["AP", "M", "P", "Popup", "Parent", "NM", "AS"]
        for num in touched.sorted() {
            guard let new = store.object(num)?.dict, new["Subtype"] != nil, new["Rect"] != nil,
                  store.resolve(new["Subtype"]).name != "Widget" else { continue }
            let old = store.original(num)?.dict ?? [:]
            guard new["AP"] == nil && new != old || new.contains(where: { !ignored.contains($0.key) && old[$0.key] != $0.value })
                || old.contains(where: { !ignored.contains($0.key) && new[$0.key] == nil })
                || AKExtras.stale(old, new, touched: touched) else { continue }
            let annot = Annot(num: num, doc: doc)
            annot.touch()
            AnnotationArt.refresh(annot)
        }
        FieldAppearance.refresh(changedIn: doc) { [formFiller] in formFiller.shown($0) }
    }

    private func _changed(previous: PDFStore.Diff) {
        let touched = previous.touched
        renderer.invalidate(touched)
        let tree = doc.affectsTree(touched)
        if tree { doc.reload() }
        var content = tree
        var pages: Set<Int> = []
        for num in touched {
            let old = previous.previous(num, in: store)?.dict
            let new = store.object(num)?.dict
            if let page = doc.page(num: num) {
                if Page.drawn.contains(where: { old?[$0] != new?[$0] }) { content = true }
                if let index = page.index { pages.insert(index) }
            } else if let index = doc.owner(of: num)?.index {
                pages.insert(index)
            }
        }
        if content {
            renderer.reset()
            _dropText()
            search.refresh()
            contentChanged.send()
        }
        pages.forEach(pageChanged.send)
        if touched.contains(where: { FormActions.affects(previous.previous($0, in: store)) || FormActions.affects(store.object($0)) }) {
            formFiller.reloadScripts()
        }
        pointer.prune(editor: self)
        objectWillChange.send()
    }
}
