import AppKit
import Combine
import CoreGraphics
import SwiftUI

enum PageDisplay: String, CaseIterable {
    case continuous
    case single
    case twoPages

    var title: String {
        switch self {
        case .continuous: String(localized: "Continuous Scroll")
        case .single: String(localized: "Single Page")
        case .twoPages: String(localized: "Two Pages")
        }
    }
}

struct Reveal {
    var page: Int
    var rects: [CGRect] = []
    var flash = false
}

@MainActor
final class ReaderModel: ObservableObject {
    static let zoomKey = "PDFEditor.reader.fitFactor"
    static let displayKey = "PDFEditor.reader.display"
    static let zoomStyle = FloatingPointFormatStyle<Double>.Percent().precision(.fractionLength(0))

    @Published private(set) var fileName = ""
    @Published var fileURL: URL?
    @Published private(set) var pageCount = 0 {
        didSet {
            if let last = selection.last, last >= pageCount { selection = selection.filteredIndexSet { $0 < pageCount } }
        }
    }

    @Published var selection = IndexSet()
    @Published private(set) var frames: [PageFrame] = []
    @Published private(set) var contentSize = CGSize.zero
    @Published private(set) var zoom: CGFloat
    @Published private(set) var currentPage = 0
    @Published var display: PageDisplay {
        didSet { _redisplay(from: oldValue) }
    }

    @Published private(set) var contactSheet = false
    @Published var query = "" {
        didSet {
            if query != oldValue { _search() }
        }
    }

    let showInspector = PassthroughSubject<Bool, Never>()
    @Published var inspectorTab = InspectorTab.info
    @Published var searchMode: SearchMode {
        didSet {
            UserDefaults.standard.set(searchMode.rawValue, forKey: SearchMode.key)
            if !query.isEmpty { _search() }
        }
    }

    @Published var lastError: String?
    @Published private(set) var editor: DocumentEditor?
    let findRequested = PassthroughSubject<Void, Never>()
    var viewportSize: CGSize = .zero {
        didSet { if unfitted { _fitStored() } }
    }

    private var unfitted = false
    private var pendingReveal: Reveal?

    private(set) var file: PDFFile?
    private var editorChanges: Set<AnyCancellable> = []
    private(set) var documentGeneration = 0
    private(set) var cache = RenderStore()
    private(set) var sheet = RenderStore(thumbnailBytes: 16 << 20, detailBytes: 0)
    private var drawings: [Int: (index: Int, drawing: [PDFValue?])] = [:]
    private(set) var pageSizes: [CGSize] = []
    private var rows: [Range<Int>] = []
    private(set) var scheduler: ViewportScheduler?
    private var zoomPersistenceScheduled = false
    private var openTask: Task<Void, Never>?
    private let memoryPressure = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
    private let documentLoader: @Sendable (Data, String) async -> PDFFile?
    private var password = ""

    convenience init() {
        self.init { data, password in
            await Task.detached(priority: .userInitiated) {
                PDFFile(data: data, password: password)
            }.value
        }
    }

    init(documentLoader: @escaping @Sendable (Data, String) async -> PDFFile?) {
        self.documentLoader = documentLoader
        zoom = 1
        display = UserDefaults.standard.string(forKey: Self.displayKey).flatMap(PageDisplay.init(rawValue:)) ?? .continuous
        searchMode = UserDefaults.standard.string(forKey: SearchMode.key).flatMap(SearchMode.init(rawValue:)) ?? .any
        memoryPressure.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.relieveMemory()
            }
        }
        memoryPressure.activate()
    }

    deinit {
        memoryPressure.cancel()
    }

    var zoomText: String {
        Double(zoom).formatted(Self.zoomStyle)
    }

    var statusLine: String {
        guard file != nil else { return String(localized: "Open a PDF to start reading.") }
        let page = String(localized: "Page \(min(currentPage + 1, max(pageCount, 1))) of \(pageCount)")
        return [fileName, page, zoomText].joined(separator: " · ")
    }

    @discardableResult
    func open(_ data: Data, name: String, document: PDFFileDocument? = nil, undoManager: UndoManager? = nil) -> Task<Void, Never> {
        let loader = documentLoader
        openTask?.cancel()
        let task = Task { @MainActor in
            var opened = await loader(data, "")
            var password = ""
            while let locked = opened, locked.isLocked {
                guard let entered = await PasswordPrompt.ask(name, in: nil) else {
                    self.lastError = String(localized: "This PDF is password protected.")
                    return
                }
                password = entered
                opened = await loader(data, entered)
            }
            guard !Task.isCancelled else { return }
            guard let opened, let doc = document?.doc ?? (try? Doc(data: data, password: password)) else {
                self.lastError = String(localized: "This file could not be opened as a PDF.")
                return
            }
            document?.doc = doc
            self.password = password
            self.adopt(opened, name: name, editor: DocumentEditor(doc: doc, undoManager: undoManager ?? UndoManager()))
        }
        openTask = task
        return task
    }

    func setZoom(_ proposed: CGFloat) {
        let next = PageLayout.clamp(proposed)
        guard next != zoom else { return }
        zoom = next
        relayout()
        scheduleZoomPersistence()
    }

    func zoomIn() {
        setZoom(zoom * 1.1)
    }

    func zoomOut() {
        setZoom(zoom * 0.9)
    }

    var canZoomIn: Bool {
        zoom < PageLayout.maxZoom
    }

    var canZoomOut: Bool {
        zoom > PageLayout.minZoom
    }

    var fitWidthZoom: CGFloat? {
        PageLayout.fit(pageSizes: pageSizes, rows: rows, in: viewportSize)?.width
    }

    var fitPageZoom: CGFloat? {
        PageLayout.fit(pageSizes: pageSizes, rows: rows, in: viewportSize)?.page
    }

    func snapZoom(for zoom: CGFloat) -> CGFloat? {
        guard let widest = rows.map({ PageLayout.span(pageSizes[$0]).width }).max() else { return nil }
        return [fitWidthZoom, fitPageZoom]
            .compactMap(\.self)
            .filter { abs($0 - zoom) * widest <= 45 }
            .min { abs($0 - zoom) < abs($1 - zoom) }
    }

    func fitPage() {
        if let fit = fitPageZoom {
            setZoom(fit)
        }
    }

    func fitWidth() {
        if let fit = fitWidthZoom {
            setZoom(fit)
        }
    }

    func noteVisiblePage(_ page: Int) {
        guard page != currentPage else { return }
        currentPage = page
    }

    func reveal(page: Int, rects: [CGRect] = [], flash: Bool = false) {
        currentPage = page
        pendingReveal = Reveal(page: page, rects: rects, flash: flash)
        if display != .continuous {
            relayout()
        }
        objectWillChange.send()
    }

    func page(turning step: Int) -> Int? {
        guard let row = _row, rows.indices.contains(row + step) else { return nil }
        return rows[row + step].lowerBound
    }

    func consumeReveal() -> Reveal? {
        defer { pendingReveal = nil }
        return pendingReveal
    }

    func toggleContactSheet() {
        contactSheet.toggle()
        if contactSheet {
            selection = [currentPage]
        } else {
            reveal(page: currentPage)
        }
    }

    var pageTools: PageTools? {
        editor.map { PageTools(model: self, editor: $0) }
    }

    func select(_ pages: IndexSet) {
        guard contactSheet else { return }
        selection = pages
        if let first = pages.first { noteVisiblePage(first) }
    }

    func openPage(_ page: Int) {
        noteVisiblePage(page)
        toggleContactSheet()
    }

    func close() {
        openTask?.cancel()
        scheduler?.cancelAll()
        scheduler = nil
        editorChanges = []
        editor?.close()
        editor = nil
        file = nil
        drawings = [:]
        cache = cache.keeping([:])
        sheet = sheet.keeping([:])
    }

    func relieveMemory() {
        cache.details.removeAll { _ in true }
        file?.reopen()
    }

    func find() {
        findRequested.send()
    }

    func findNext() {
        editor?.search.step(1)
    }

    func findPrevious() {
        editor?.search.step(-1)
    }

    func useSelectionForFind() {
        if let text = editor?.selectTool.selection?.string, !text.isEmpty { query = text }
    }

    func jumpToSelection() {
        guard let editor else { return }
        if let selection = editor.selectTool.selection, let page = selection.indices.first {
            reveal(page: page, rects: selection.lineRects(at: page))
        } else if let hit = editor.search.hit {
            reveal(page: hit.page, rects: hit.rects)
        }
    }

    private func _search() {
        let terms = searchMode.terms(query)
        if terms.isEmpty {
            if inspectorTab == .search {
                if editor?.hasOptions == true { inspectorTab = .format } else { showInspector.send(false) }
            }
        } else {
            inspectorTab = .search
            showInspector.send(true)
        }
        editor?.search.run(terms)
    }

    var inspectorTabs: [InspectorTab] {
        InspectorTab.allCases.filter { $0 != .format || editor?.hasOptions == true }
    }

    private func _showOptions(_ shows: Bool) {
        showInspector.send(shows)
        if shows {
            inspectorTab = .format
        } else if inspectorTab == .format {
            inspectorTab = .info
        }
    }

    private func adopt(_ opened: PDFFile, name: String, editor: DocumentEditor) {
        drawings = [:]
        _install(opened, pages: editor.doc.pages)
        unfitted = true
        _fitStored()
        self.editor = editor
        editorChanges = []
        editor.navigation
            .sink { [weak self] page in self?.reveal(page: page) }
            .store(in: &editorChanges)
        editor.contentChanged
            .sink { [weak self] in self?.reloadContent() }
            .store(in: &editorChanges)
        editor.search.$current
            .compactMap { [weak editor] in editor?.search.hit(at: $0) }
            .sink { [weak self] hit in self?.reveal(page: hit.page, rects: hit.rects, flash: true) }
            .store(in: &editorChanges)
        editor.objectWillChange
            .merge(with: editor.pageChanged.map { _ in })
            .receive(on: DispatchQueue.main)
            .compactMap { [weak editor] in editor?.hasOptions }
            .prepend(false)
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] in self?._showOptions($0) }
            .store(in: &editorChanges)
        fileName = name
        currentPage = 0
        pendingReveal = Reveal(page: 0)
        lastError = nil
    }

    private func _install(_ opened: PDFFile, pages: [Page]) {
        let drawn = Dictionary(uniqueKeysWithValues: pages.enumerated().map { ($1.num, (index: $0, drawing: $1.drawing)) })
        let moves = drawn.reduce(into: [Int: RenderMove]()) { moves, page in
            guard let old = drawings[page.key], let turns = Page.turns(from: old.drawing, to: page.value.drawing) else { return }
            let size = pageSizes.indices.contains(old.index) ? pageSizes[old.index] : .zero
            moves[old.index] = RenderMove(page: page.value.index, turns: turns, size: size)
        }
        drawings = drawn
        documentGeneration += 1
        file = opened
        pageCount = pages.count
        scheduler?.cancelAll()
        cache = cache.keeping(moves)
        sheet = sheet.keeping(moves)
        scheduler = ViewportScheduler(renderer: opened, cache: cache)
        pageSizes = pages.map(\.displaySize)
        relayout()
    }

    private func scheduleZoomPersistence() {
        guard !zoomPersistenceScheduled else { return }
        zoomPersistenceScheduled = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.zoomPersistenceScheduled = false
                if let fit = self.fitWidthZoom {
                    UserDefaults.standard.set(Double(self.zoom / fit), forKey: Self.zoomKey)
                }
            }
        }
    }

    private func _fitStored() {
        guard let fit = fitWidthZoom else { return }
        unfitted = false
        let stored = UserDefaults.standard.double(forKey: Self.zoomKey)
        zoom = PageLayout.clamp(fit * (stored == 0 ? 1 : stored))
        relayout()
    }

    private func reloadContent() {
        guard let editor, let reloaded = PDFFile(parts: editor.store.parts(), password: password) else { return }
        _install(reloaded, pages: editor.doc.pages)
    }

    private var _row: Int? {
        rows.firstIndex { $0.contains(currentPage) } ?? rows.indices.last
    }

    private func _redisplay(from old: PageDisplay) {
        guard display != old else { return }
        UserDefaults.standard.set(display.rawValue, forKey: Self.displayKey)
        relayout()
        if let fit = display == .continuous ? fitWidthZoom : fitPageZoom {
            setZoom(fit)
        }
        reveal(page: currentPage)
    }

    private func relayout() {
        rows = PageLayout.rows(count: pageSizes.count, display: display)
        let shown = display == .continuous ? rows[...] : _row.map { rows[$0 ... $0] } ?? []
        let layout = PageLayout.layout(pageSizes: pageSizes, rows: shown, zoom: zoom)
        frames = layout.frames
        contentSize = layout.content
    }
}
