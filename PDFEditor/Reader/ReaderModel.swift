import AppKit
import Combine
import CoreGraphics
import os
import UniformTypeIdentifiers

@MainActor
final class ReaderModel: ObservableObject {
    @Published private(set) var fileName = ""
    @Published private(set) var pageCount = 0
    @Published private(set) var frames: [PageFrame] = []
    @Published private(set) var contentSize = CGSize.zero
    @Published private(set) var zoom: CGFloat
    @Published private(set) var currentPage = 0
    @Published var query = ""
    @Published private(set) var hits: [SearchHit] = []
    @Published private(set) var indexReady = false
    @Published private(set) var isIndexing = false
    @Published var lastError: String?
    @Published private(set) var scrollToken = 0
    var viewportSize: CGSize = .zero
    private var pendingReveal: Int?

    private(set) var file: PDFFile?
    private(set) var documentGeneration = 0
    private(set) var cache = RenderStore()
    private var pageSizes: [CGSize] = []
    private(set) var scheduler: ViewportScheduler?
    private var zoomPersistenceScheduled = false
    private var openTask: Task<Void, Never>?
    private var indexTask: Task<Void, Never>?
    private var extractionCancellation: ExtractionCancellation?
    private let scope = SecurityScope()
    private let search = SearchIndex()
    private let memoryPressure = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
    private let documentLoader: @Sendable (URL) async -> PDFFile?
    private let textLoader: @Sendable (URL, @escaping @Sendable () -> Bool) async -> [String]

    convenience init() {
        self.init(
            documentLoader: { url in
                await Task.detached(priority: .userInitiated) {
                    PDFFile(url: url)
                }.value
            },
            textLoader: { url, isCancelled in
                await Task.detached(priority: .utility) {
                    PDFText.pages(at: url, isCancelled: isCancelled)
                }.value
            }
        )
    }

    init(
        documentLoader: @escaping @Sendable (URL) async -> PDFFile?,
        textLoader: @escaping @Sendable (URL, @escaping @Sendable () -> Bool) async -> [String]
    ) {
        self.documentLoader = documentLoader
        self.textLoader = textLoader
        let stored = UserDefaults.standard.double(forKey: AppSettings.zoomKey)
        zoom = stored == 0 ? 1 : PageLayout.clamp(CGFloat(stored))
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

    var statusLine: String {
        guard file != nil else { return "Open a PDF to start reading." }
        let page = "Page \(min(currentPage + 1, max(pageCount, 1))) of \(pageCount)"
        let percent = "\(Int((zoom * 100).rounded()))%"
        let indexing = isIndexing ? " · Indexing" : ""
        return "\(fileName) · \(page) · \(percent)\(indexing)"
    }

    func openPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        open(url: url)
    }

    @discardableResult
    func open(url: URL) -> Task<Void, Never> {
        let scoped = url.startAccessingSecurityScopedResource()
        let loader = documentLoader
        openTask?.cancel()
        let task = Task { @MainActor in
            await self.finishOpen(url: url, scoped: scoped, loader: loader)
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
        guard let widest = pageSizes.map(\.width).max(), widest > 0, viewportSize.width > 0 else { return nil }
        return PageLayout.clamp((viewportSize.width - PageLayout.margin * 2) / widest)
    }

    var fitPageZoom: CGFloat? {
        guard let fit = fitWidthZoom, let tallest = pageSizes.map(\.height).max(), tallest > 0, viewportSize.height > 0 else { return nil }
        return PageLayout.clamp(min(fit, (viewportSize.height - PageLayout.margin * 2) / tallest))
    }

    func snapZoom(for zoom: CGFloat) -> CGFloat? {
        guard let widest = pageSizes.map(\.width).max() else { return nil }
        return [fitWidthZoom, fitPageZoom]
            .compactMap(\.self)
            .filter { abs($0 - zoom) * widest <= 45 }
            .min { abs($0 - zoom) < abs($1 - zoom) }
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

    func reveal(page: Int) {
        pendingReveal = page
        scrollToken += 1
    }

    func consumeReveal() -> Int? {
        defer { pendingReveal = nil }
        return pendingReveal
    }

    func relieveMemory() {
        cache.details.removeAll { _ in true }
        file?.reopen()
    }

    func runSearch() {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else {
            hits = []
            return
        }
        guard file != nil else { return }
        let generation = documentGeneration
        if indexReady {
            publishHits(matching: needle, generation: generation)
            return
        }
        guard indexTask == nil else { return }
        beginIndexing(generation: generation)
    }

    private func finishOpen(
        url: URL,
        scoped: Bool,
        loader: @Sendable (URL) async -> PDFFile?
    ) async {
        if Task.isCancelled {
            stopScope(url, scoped)
            return
        }
        let opened = await loader(url)
        if Task.isCancelled {
            stopScope(url, scoped)
            return
        }
        guard let opened else {
            stopScope(url, scoped)
            lastError = "This file could not be opened as a PDF."
            return
        }
        if Task.isCancelled {
            stopScope(url, scoped)
            return
        }
        if opened.isLocked {
            stopScope(url, scoped)
            lastError = "This PDF is password protected."
            return
        }
        if Task.isCancelled {
            stopScope(url, scoped)
            return
        }
        scope.exchange(to: scoped ? url : nil)
        await adopt(opened)
    }

    private func beginIndexing(generation: Int) {
        guard let url = file?.url else { return }
        isIndexing = true
        extractionCancellation?.cancel()
        let cancellation = ExtractionCancellation()
        extractionCancellation = cancellation
        let loader = textLoader
        indexTask = Task {
            let signpost = OSSignposter.reader.beginInterval("TextIndexing", id: OSSignposter.reader.makeSignpostID())
            defer { OSSignposter.reader.endInterval("TextIndexing", signpost) }
            let pages = await loader(url) { cancellation.isCancelled }
            guard !cancellation.isCancelled, !Task.isCancelled, self.documentGeneration == generation else { return }
            let installed = await self.search.replace(with: pages, documentGeneration: generation)
            guard installed,
                  !cancellation.isCancelled,
                  !Task.isCancelled,
                  self.documentGeneration == generation else { return }
            self.indexReady = true
            self.isIndexing = false
            self.indexTask = nil
            let needle = self.query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !needle.isEmpty else { return }
            let found = await self.search.hits(matching: needle)
            guard self.documentGeneration == generation,
                  self.query.trimmingCharacters(in: .whitespacesAndNewlines) == needle else { return }
            self.hits = found
        }
    }

    private func publishHits(matching needle: String, generation: Int) {
        Task {
            let found = await search.hits(matching: needle)
            guard documentGeneration == generation,
                  query.trimmingCharacters(in: .whitespacesAndNewlines) == needle else { return }
            hits = found
        }
    }

    private func adopt(_ opened: PDFFile) async {
        indexTask?.cancel()
        extractionCancellation?.cancel()
        indexTask = nil
        extractionCancellation = nil
        documentGeneration += 1
        let generation = documentGeneration
        file = opened
        fileName = opened.url.deletingPathExtension().lastPathComponent
        pageCount = opened.pageCount
        currentPage = 0
        pendingReveal = 0
        hits = []
        indexReady = false
        isIndexing = false
        lastError = nil
        let fresh = RenderStore()
        cache = fresh
        scheduler?.cancelAll()
        scheduler = ViewportScheduler(renderer: opened, cache: fresh)
        pageSizes = opened.pageSizes
        relayout()
        await search.prepare(forDocumentGeneration: generation)
    }

    private func scheduleZoomPersistence() {
        guard !zoomPersistenceScheduled else { return }
        zoomPersistenceScheduled = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.zoomPersistenceScheduled = false
                UserDefaults.standard.set(Double(self.zoom), forKey: AppSettings.zoomKey)
            }
        }
    }

    private func relayout() {
        let layout = PageLayout.layout(pageSizes: pageSizes, zoom: zoom)
        frames = layout.frames
        contentSize = layout.content
    }

    private func stopScope(_ url: URL, _ scoped: Bool) {
        if scoped {
            url.stopAccessingSecurityScopedResource()
        }
    }
}

private final class ExtractionCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }
}

private final class SecurityScope: @unchecked Sendable {
    private let lock = NSLock()
    private var url: URL?

    func exchange(to next: URL?) {
        lock.lock()
        let previous = url
        url = next
        lock.unlock()
        if let previous {
            previous.stopAccessingSecurityScopedResource()
        }
    }

    deinit {
        lock.lock()
        let current = url
        url = nil
        lock.unlock()
        current?.stopAccessingSecurityScopedResource()
    }
}
