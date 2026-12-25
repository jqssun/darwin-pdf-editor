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

enum ZoomFit: Int {
    case none
    case width
    case page
}

enum ZoomRequest {
    case scale(CGFloat)
    case area(page: Int, rect: CGRect)
}

struct Reveal {
    var page: Int
    var rects: [CGRect] = []
    var flash = false
    var point: CGPoint?
    var end = false

    var bounds: CGRect? {
        rects.isEmpty ? nil : rects.reduce(CGRect.null) { $0.union($1) }
    }
}

@MainActor
final class ReaderModel: ObservableObject {
    static let zoomKey = "PDFEditor.reader.fitFactor"
    static let fitKey = "PDFEditor.reader.fit"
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
    let viewportChanged = PassthroughSubject<Void, Never>()
    private(set) var frames: [PageFrame] = [] {
        didSet { viewportChanged.send() }
    }

    private(set) var contentSize = CGSize.zero {
        didSet { viewportChanged.send() }
    }

    private(set) var zoom: CGFloat {
        didSet { viewportChanged.send() }
    }

    private(set) var fit = ZoomFit.none
    @Published private(set) var currentPage = 0 {
        didSet { if currentPage != oldValue, fit == .page { _apply(fit: .page) } }
    }

    @Published var magnifies = false
    var magnifierLevel = Magnifier.level
    @Published var display: PageDisplay {
        didSet { _redisplay(from: oldValue) }
    }

    @Published private(set) var contactSheet = false
    @Published var query = ""

    let showInspector = PassthroughSubject<Bool, Never>()
    let showOptions = PassthroughSubject<Bool, Never>()
    @Published var inspectorTab = InspectorTab.info
    @Published var showsFormat = false
    var restoreInspector: Bool?
    @Published var compact = false {
        didSet {
            guard compact else { return }
            restoreInspector = nil
            if showsFormat { showsFormat = false }
        }
    }
    @Published var sidebarTab: SidebarTab {
        didSet { UserDefaults.standard.set(sidebarTab.rawValue, forKey: SidebarTab.key) }
    }

    @Published var searchMode: SearchMode {
        didSet {
            UserDefaults.standard.set(searchMode.rawValue, forKey: SearchMode.key)
            if !query.isEmpty { _search() }
        }
    }

    @Published var lastError: String?
    @Published private(set) var editor: DocumentEditor?
    weak var presenter: Presenter?
    let findRequested = PassthroughSubject<Void, Never>()
    let relieved = PassthroughSubject<Void, Never>()
    var viewportSize: CGSize = .zero {
        didSet {
            guard viewportSize != oldValue else { return }
            if unfitted { _fitStored() } else if fit != .none { _apply(fit: fit) }
        }
    }

    private var unfitted = false
    private var pendingReveal: Reveal?
    var sheetSpot: Reveal?
    var sheetEditing = false
    private var history: [Reveal] = []
    private var place = 0
    private var pendingZoom: ZoomRequest?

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
    private var searches: AnyCancellable?
    private let memoryPressure = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
    private var password = ""

    init() {
        zoom = 1
        display = UserDefaults.standard.string(forKey: Self.displayKey).flatMap(PageDisplay.init(rawValue:)) ?? .continuous
        searchMode = UserDefaults.standard.string(forKey: SearchMode.key).flatMap(SearchMode.init(rawValue:)) ?? .any
        sidebarTab = UserDefaults.standard.string(forKey: SidebarTab.key).flatMap(SidebarTab.init(rawValue:)) ?? .thumbnails
        memoryPressure.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.relieveMemory()
            }
        }
        memoryPressure.activate()
        searches = $query
            .debounce(for: .milliseconds(150), scheduler: DispatchQueue.main)
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in self?._search() }
    }

    deinit {
        memoryPressure.cancel()
    }

    var zoomText: String {
        Double(zoom).formatted(Self.zoomStyle)
    }

    var statusLine: String {
        guard file != nil else { return String(localized: "Open a PDF to start reading.") }
        let page = editor?.doc.label(at: currentPage).map { String(localized: "Page \($0) of \(pageCount)") }
            ?? String(localized: "Page \(min(currentPage + 1, max(pageCount, 1))) of \(pageCount)")
        return (contactSheet ? [fileName, page] : [fileName, page, zoomText]).joined(separator: " · ")
    }

    @discardableResult
    func open(_ document: PDFFileDocument, on presenter: Presenter?) -> Task<Void, Never> {
        let data = document.data ?? Data()
        let parses = document.doc == nil
        openTask?.cancel()
        let task = Task { @MainActor in
            var password = document.password
            var loaded = await Self._load(data, password: password, parses: parses)
            while let locked = loaded.file, locked.isLocked {
                guard let entered = await PasswordPrompt.ask(document.title, on: presenter) else {
                    self.lastError = String(localized: "This PDF is password protected.")
                    return
                }
                password = entered
                loaded = await Self._load(data, password: entered, parses: parses)
            }
            guard !Task.isCancelled else { return }
            do {
                guard let file = loaded.file, let doc = try document.doc ?? loaded.doc?.get() else { throw PDFFileReader.Unsupported() }
                document.doc = doc
                self.password = password
                self.adopt(file, name: document.title, editor: DocumentEditor(doc: doc, undoManager: document.undoManager ?? UndoManager()))
            } catch {
                self.lastError = PDFFileDocument.reason(for: error)
            }
        }
        openTask = task
        return task
    }

    private nonisolated static func _load(_ data: Data, password: String, parses: Bool) async -> _Loaded {
        await Task.detached(priority: .userInitiated) {
            let file = PDFFile(data: data, password: password)
            guard parses, file?.isLocked == false else { return _Loaded(file: file, doc: nil) }
            return _Loaded(file: file, doc: Result { try Doc(data: data, password: password) })
        }.value
    }

    func noteVisiblePage(_ page: Int) {
        guard page != currentPage else { return }
        currentPage = page
    }

    func reveal(page: Int, rects: [CGRect] = [], flash: Bool = false, end: Bool = false) {
        _reveal(Reveal(page: page, rects: rects, flash: flash, end: end))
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
        magnifies = false
        if contactSheet {
            sheetSpot = _here
            selection = [currentPage]
        } else {
            _reveal(_sheetExit)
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
        cache.thumbnails.removeAll { _ in true }
        sheet.thumbnails.removeAll { _ in true }
        editor?.renderer.reset()
        relieved.send()
        file?.reopen()
    }

    private func _showOptions(_ shows: Bool) {
        if !compact || !shows { showOptions.send(shows) }
    }

    private func _reveal(_ target: Reveal) {
        currentPage = target.page
        pendingReveal = target
        if display != .continuous {
            relayout()
        }
        objectWillChange.send()
    }

    private func adopt(_ opened: PDFFile, name: String, editor: DocumentEditor) {
        drawings = [:]
        history = []
        place = 0
        _install(opened, pages: editor.doc.pages)
        unfitted = true
        _fitStored()
        editor.model = self
        self.editor = editor
        editorChanges = []
        editor.navigation
            .sink { [weak self] page in self?.go(to: page) }
            .store(in: &editorChanges)
        editor.contentChanged
            .sink { [weak self] in self?.reloadContent() }
            .store(in: &editorChanges)
        editor.marquee.began
            .sink { [weak self] in
                self?.inspectorTab = .crop
                self?.showInspector.send(true)
            }
            .store(in: &editorChanges)
        editor.search.$current
            .compactMap { [weak editor] in editor?.search.hit(at: $0) }
            .sink { [weak self] hit in self?.go(to: hit.page, rects: hit.rects, flash: true) }
            .store(in: &editorChanges)
        editor.objectWillChange
            .receive(on: DispatchQueue.main)
            .compactMap { [weak editor] in editor?.hasOptions }
            .prepend(false)
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] in self?._showOptions($0) }
            .store(in: &editorChanges)
        fileName = name
        currentPage = 0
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

    private var _defaultFit: ZoomFit {
        display == .continuous ? .width : .page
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
        _apply(fit: _defaultFit)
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

extension ReaderModel {
    func setZoom(_ proposed: CGFloat, refit: Bool = false) {
        _apply(proposed, fit: refit ? _fit(near: PageLayout.clamp(proposed)) : .none)
    }

    func zoomIn() {
        setZoom(zoom * 1.1, refit: true)
    }

    func zoomOut() {
        setZoom(zoom * 0.9, refit: true)
    }

    func cancelFit() {
        _apply(fit: .none)
    }

    func request(_ zoom: ZoomRequest) {
        cancelFit()
        pendingZoom = zoom
        objectWillChange.send()
    }

    func consumeZoom() -> ZoomRequest? {
        defer { pendingZoom = nil }
        return pendingZoom
    }

    var canZoomIn: Bool {
        zoom < PageLayout.maxZoom
    }

    var canZoomOut: Bool {
        zoom > PageLayout.minZoom
    }

    var fitWidthZoom: CGFloat? {
        PageLayout.fitWidth(pageSizes: pageSizes, rows: rows, in: viewportSize)
    }

    var fitPageZoom: CGFloat? {
        _row.flatMap { PageLayout.fitPage(pageSizes: pageSizes, row: rows[$0], in: viewportSize) }
    }

    func canFit(_ mode: ZoomFit) -> Bool {
        fit != mode && _zoom(fitting: mode).map { $0 <= PageLayout.maxZoom } == true
    }

    func snapZoom(for zoom: CGFloat) -> CGFloat? {
        guard let widest = rows.map({ PageLayout.span(pageSizes[$0]).width }).max() else { return nil }
        return [fitWidthZoom, fitPageZoom]
            .compactMap(\.self)
            .filter { abs($0 - zoom) * widest <= 45 }
            .min { abs($0 - zoom) < abs($1 - zoom) }
    }

    func fitPage() {
        _apply(fit: .page)
    }

    func fitWidth() {
        _apply(fit: .width)
    }

    private func _apply(_ proposed: CGFloat? = nil, fit mode: ZoomFit) {
        if fit != mode { fit = mode }
        guard let target = proposed ?? _zoom(fitting: mode) else { return _persist() }
        let next = PageLayout.clamp(target)
        if next != zoom {
            zoom = next
            relayout()
        }
        _persist()
    }

    private func _zoom(fitting mode: ZoomFit) -> CGFloat? {
        switch mode {
        case .none: nil
        case .width: fitWidthZoom
        case .page: fitPageZoom
        }
    }

    private func _fit(near zoom: CGFloat) -> ZoomFit {
        let order: [ZoomFit] = display == .continuous ? [.width, .page] : [.page, .width]
        return order.first { _zoom(fitting: $0).map { abs(zoom - $0) < 0.005 } == true } ?? .none
    }

    private func _persist() {
        guard !unfitted, !zoomPersistenceScheduled else { return }
        zoomPersistenceScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            zoomPersistenceScheduled = false
            let defaults = UserDefaults.standard
            defaults.set(fit.rawValue, forKey: Self.fitKey)
            if let width = fitWidthZoom { defaults.set(Double(zoom / width), forKey: Self.zoomKey) }
        }
    }

    private func _fitStored() {
        guard let width = fitWidthZoom else { return }
        unfitted = false
        let defaults = UserDefaults.standard
        let mode = (defaults.object(forKey: Self.fitKey) as? Int).flatMap(ZoomFit.init(rawValue:)) ?? _defaultFit
        let stored = defaults.double(forKey: Self.zoomKey)
        _apply(mode == .none ? width * (stored == 0 ? 1 : stored) : nil, fit: mode)
        reveal(page: 0)
    }
}

extension ReaderModel {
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
            go(to: page, rects: selection.lineRects(at: page))
        } else if let hit = editor.search.hit {
            go(to: hit.page, rects: hit.rects)
        }
    }

    private func _search() {
        let terms = searchMode.terms(query)
        if terms.isEmpty {
            if inspectorTab == .search {
                if !compact, editor?.hasOptions == true { showsFormat = true } else { showInspector.send(false) }
            }
        } else {
            inspectorTab = .search
            showInspector.send(true)
        }
        editor?.search.run(terms)
    }
}

extension ReaderModel {
    func go(to page: Int, rects: [CGRect] = [], flash: Bool = false, end: Bool = false) {
        let target = Reveal(page: page, rects: rects, flash: flash, end: end)
        let moves = if let bounds = target.bounds {
            editor?.host?.visibleRect(on: page)?.contains(bounds) != true
        } else {
            page != currentPage
        }
        if moves { _push(_here) }
        _reveal(target)
    }

    var canGoBack: Bool {
        place > 0
    }

    var canGoForward: Bool {
        place + 1 < history.count
    }

    func goBack() {
        guard canGoBack else { return }
        if place >= history.count {
            _push(_here)
            place = history.count - 1
        }
        place -= 1
        _reveal(history[place])
    }

    func goForward() {
        guard canGoForward else { return }
        place += 1
        _reveal(history[place])
    }

    var _here: Reveal? {
        guard let editor else { return nil }
        return editor.host?.topLeft.map { Reveal(page: $0.index, point: $0.point) } ?? Reveal(page: currentPage)
    }

    func _push(_ spot: Reveal?) {
        guard let spot else { return }
        if place < history.count { history.removeSubrange(place...) }
        history.append(spot)
        place += 1
    }
}

private struct _Loaded: @unchecked Sendable {
    let file: PDFFile?
    let doc: Result<Doc, any Error>?
}
