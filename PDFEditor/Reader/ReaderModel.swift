import AppKit
import Combine
import CoreGraphics
import SwiftUI

enum PageDisplay: String, CaseIterable {
    case continuous
    case single
    case twoPages

    var title: LocalizedStringKey {
        switch self {
        case .continuous: "Continuous Scroll"
        case .single: "Single Page"
        case .twoPages: "Two Pages"
        }
    }
}

@MainActor
final class ReaderModel: ObservableObject {
    static let zoomKey = "PDFEditor.reader.zoom"
    static let displayKey = "PDFEditor.reader.display"

    @Published private(set) var fileName = ""
    @Published private(set) var pageCount = 0
    @Published private(set) var frames: [PageFrame] = []
    @Published private(set) var contentSize = CGSize.zero
    @Published private(set) var zoom: CGFloat
    @Published private(set) var currentPage = 0
    @Published var display: PageDisplay {
        didSet { _redisplay(from: oldValue) }
    }

    @Published private(set) var contactSheet = false
    @Published var query = ""
    @Published var showsInspector = false
    @Published var inspectorTab = InspectorTab.info
    @Published var searchMode: SearchMode {
        didSet {
            UserDefaults.standard.set(searchMode.rawValue, forKey: SearchMode.key)
            if !query.isEmpty { runSearch() }
        }
    }

    @Published var lastError: String?
    @Published private(set) var editor: DocumentEditor?
    var viewportSize: CGSize = .zero
    private var pendingReveal: (page: Int, rect: CGRect?)?

    private(set) var file: PDFFile?
    private var editorChanges: Set<AnyCancellable> = []
    private(set) var documentGeneration = 0
    private(set) var cache = RenderStore()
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
        let stored = UserDefaults.standard.double(forKey: Self.zoomKey)
        zoom = stored == 0 ? 1 : PageLayout.clamp(CGFloat(stored))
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
        Double(zoom).formatted(.percent.precision(.fractionLength(0)))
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

    func reveal(page: Int, rect: CGRect? = nil) {
        currentPage = page
        pendingReveal = (page, rect)
        if display != .continuous {
            relayout()
        }
        objectWillChange.send()
    }

    func page(turning step: Int) -> Int? {
        guard let row = _row, rows.indices.contains(row + step) else { return nil }
        return rows[row + step].lowerBound
    }

    func consumeReveal() -> (page: Int, rect: CGRect?)? {
        defer { pendingReveal = nil }
        return pendingReveal
    }

    func toggleContactSheet() {
        contactSheet.toggle()
        if !contactSheet { reveal(page: currentPage) }
    }

    func openPage(_ page: Int) {
        noteVisiblePage(page)
        toggleContactSheet()
    }

    func relieveMemory() {
        cache.details.removeAll { _ in true }
        file?.reopen()
    }

    func runSearch() {
        let terms = searchMode.terms(query)
        if terms.isEmpty {
            if inspectorTab == .search { showsInspector = false }
        } else {
            inspectorTab = .search
            showsInspector = true
        }
        editor?.search.run(terms)
    }

    private func adopt(_ opened: PDFFile, name: String, editor: DocumentEditor) {
        _install(opened)
        self.editor = editor
        editorChanges = []
        editor.navigation
            .sink { [weak self] page in self?.reveal(page: page) }
            .store(in: &editorChanges)
        editor.contentChanged
            .sink { [weak self] in self?.reloadContent() }
            .store(in: &editorChanges)
        fileName = name
        currentPage = 0
        pendingReveal = (0, nil)
        lastError = nil
    }

    private func _install(_ opened: PDFFile) {
        documentGeneration += 1
        file = opened
        pageCount = opened.pageCount
        let fresh = RenderStore()
        cache = fresh
        scheduler?.cancelAll()
        scheduler = ViewportScheduler(renderer: opened, cache: fresh)
        pageSizes = opened.pageSizes
        relayout()
    }

    private func scheduleZoomPersistence() {
        guard !zoomPersistenceScheduled else { return }
        zoomPersistenceScheduled = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.zoomPersistenceScheduled = false
                UserDefaults.standard.set(Double(self.zoom), forKey: Self.zoomKey)
            }
        }
    }

    private func reloadContent() {
        guard let data = editor?.store.data(), let reloaded = PDFFile(data: data, password: password) else { return }
        _install(reloaded)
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
