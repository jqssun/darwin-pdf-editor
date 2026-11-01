import AppKit
import PDFKit
import SwiftUI

enum ScanTool: String, CaseIterable, Identifiable {
    case enhance
    case split
    case crop
    case margins
    case recognize

    var id: Self {
        self
    }

    var name: String {
        switch self {
        case .enhance: String(localized: "Enhance Scan")
        case .split: String(localized: "Split Pages")
        case .crop: String(localized: "Crop")
        case .margins: String(localized: "Clear Margins")
        case .recognize: String(localized: "Recognize Text")
        }
    }

    var action: LocalizedStringKey {
        switch self {
        case .enhance: "Enhance…"
        case .split: "Split…"
        case .crop: "Crop…"
        case .margins: "Clear Margins…"
        case .recognize: "Recognize…"
        }
    }

    var icon: String {
        switch self {
        case .enhance: "wand.and.stars"
        case .split: "rectangle.split.2x1"
        case .crop: "crop"
        case .margins: "rectangle.dashed"
        case .recognize: "text.viewfinder"
        }
    }
}

enum PageRange: String, CaseIterable {
    case all
    case current
    case custom

    func pages(count: Int, current: Int, from: Int, to: Int) -> [Int] {
        switch self {
        case .all: Array(0 ..< count)
        case .current: count > 0 ? [min(max(current, 0), count - 1)] : []
        case .custom: from <= to ? Array(max(from, 1) - 1 ..< min(to, count)) : []
        }
    }
}

@MainActor
final class ScanJob: ObservableObject {
    enum Outcome {
        case pages([Data])
        case crop(CGRect)
        case skip
    }

    let total: Int
    @Published private(set) var done = 0
    @Published private(set) var finishing = false
    @Published private(set) var cancelled = false
    fileprivate var task: Task<Void, Never>?

    init(total: Int) {
        self.total = total
    }

    func cancel() {
        cancelled = true
        task?.cancel()
    }

    /// two pages in flight
    nonisolated static func process(
        _ data: Data,
        pages: [Int],
        work: @escaping @Sendable (Int, CGPDFPage) async throws -> Outcome,
        progress: @escaping @Sendable (Int) async -> Void
    ) async -> [Result<Outcome, Error>] {
        await withTaskGroup(of: (Int, Result<Outcome, Error>).self) { group in
            var results = [Result<Outcome, Error>](repeating: .success(.skip), count: pages.count)
            var next = 0, finished = 0
            while finished < pages.count {
                while next < pages.count, next - finished < 2, !Task.isCancelled {
                    let position = next, index = pages[position]
                    group.addTask {
                        guard let page = PageRaster.open(data, page: index) else { return (position, .failure(ScanError.content)) }
                        do {
                            return try await (position, .success(work(position, page)))
                        } catch {
                            return (position, .failure(error))
                        }
                    }
                    next += 1
                }
                guard let (position, result) = await group.next() else { break }
                results[position] = result
                finished += 1
                await progress(finished)
            }
            return results
        }
    }

    fileprivate func advance(_ count: Int) {
        done = count
    }

    fileprivate func finish() {
        finishing = true
    }
}

enum ScanError: LocalizedError {
    case content
    case recognize
    case render
    case split
    case notImage

    var errorDescription: String? {
        switch self {
        case .content: String(localized: "Couldn’t extract content image.")
        case .recognize: String(localized: "Couldn’t recognize text.")
        case .render: String(localized: "Failed to render text recognition results to PDF.")
        case .split: String(localized: "Couldn’t split content.")
        case .notImage: String(localized: "Margins can’t be cleared because the page is not an image.")
        }
    }
}

@MainActor
final class ScanSession: ObservableObject {
    static let languagesKey = "PDFEditor.scan.languages"
    static let levelKey = "PDFEditor.scan.ocrLevel"
    static let rangeKey = "PDFEditor.scan.pages"
    private static let sessions = NSMapTable<DocumentEditor, ScanSession>.weakToStrongObjects()

    private weak var editor: DocumentEditor?
    let recognizer: RecognizeTool
    let content: PageAnalysis<CGRect>
    let cropper: ContentTool
    let clearer: ContentTool
    let splitter: SplitTool
    let enhancer: EnhanceTool
    @Published var tool: ScanTool? {
        didSet { activate() }
    }

    @Published private(set) var job: ScanJob?
    @Published var notice: String?
    @Published var enhance = EnhanceSettings() {
        didSet { enhancer.settings = enhance }
    }

    @Published var sizing = false {
        didSet { _resize() }
    }

    @Published var paper = PaperSize.a4 {
        didSet { _resize() }
    }

    @Published var custom = PaperSize.a4.points ?? .zero {
        didSet { _resize() }
    }

    @Published var fill = Color.white {
        didSet { clearer.fill = NSColor(fill).cgColor }
    }

    @Published var level: OCRLevel {
        didSet {
            UserDefaults.standard.set(level.rawValue, forKey: Self.levelKey)
            languages = _supported(languages)
        }
    }

    @Published var languages: [String] {
        didSet { UserDefaults.standard.set(languages, forKey: Self.languagesKey) }
    }

    var available: [String] {
        TextRecognizer.languages(for: level)
    }

    static func of(_ editor: DocumentEditor) -> ScanSession {
        if let session = sessions.object(forKey: editor) { return session }
        let session = ScanSession(editor: editor)
        sessions.setObject(session, forKey: editor)
        return session
    }

    init(editor: DocumentEditor) {
        self.editor = editor
        let redraw: (PDFPage) -> Void = { [weak editor] page in
            guard let editor, page.document === editor.document else { return }
            editor.redraw(page: editor.document.index(for: page))
        }
        content = PageAnalysis(ContentDetector.contentRect, changed: redraw)
        cropper = ContentTool(.crop, rects: content)
        clearer = ContentTool(.margins, rects: content)
        splitter = SplitTool(cuts: PageAnalysis(ContentDetector.splitCut, changed: redraw))
        recognizer = RecognizeTool(pointer: editor.pointer)
        enhancer = EnhanceTool(pointer: editor.pointer, redraw: redraw)
        level = OCRLevel(rawValue: UserDefaults.standard.string(forKey: Self.levelKey) ?? "") ?? .accurate
        languages = UserDefaults.standard.stringArray(forKey: Self.languagesKey) ?? []
        languages = _supported(languages)
        recognizer.session = self
        enhancer.redrawAll = { [weak self] in self?._redrawAll() }
    }

    private func _resize() {
        let size = sizing ? paper.points ?? custom : nil
        if enhance.size != size { enhance.size = size }
    }

    private func _redrawAll() {
        guard let editor else { return }
        (0 ..< editor.document.pageCount).forEach(editor.redraw(page:))
    }

    func activate() {
        guard let editor, editor.mode == .scan else { return }
        let page: PageTool? = switch tool {
        case .recognize: recognizer
        case .crop: cropper
        case .margins: clearer
        case .split: splitter
        case .enhance: enhancer
        case nil: nil
        }
        editor.use(page ?? editor.pointer)
        _redrawAll()
    }

    private func _supported(_ chosen: [String]) -> [String] {
        let available = available
        let kept = chosen.filter(available.contains)
        return kept.isEmpty ? Array(available.prefix(1)) : kept
    }

    func toggle(_ language: String, on: Bool) {
        if on, !languages.contains(language) {
            languages.append(language)
        } else if !on, languages.count > 1 {
            languages.removeAll { $0 == language }
        }
    }

    func run(_ tool: ScanTool, on indices: [Int]) {
        guard let editor else { return }
        run(tool, pages: indices.compactMap { editor.document.page(at: $0) })
    }

    func run(_ tool: ScanTool, pages: [PDFPage]) {
        switch tool {
        case .recognize:
            let blank = pages.filter { !recognizer.hasText($0) }
            if blank.count < pages.count {
                notice = String(localized: "\(pages.count - blank.count) pages already have text and were skipped.")
            }
            let languages = languages, level = level
            _start(tool, blank) { page in
                let dpi = max(300, PageImages.dominant(on: page)?.dpi ?? 0)
                guard let image = PageRaster.render(page, dpi: dpi) else { throw ScanError.content }
                let words = try await TextRecognizer.recognize(image, languages: languages, level: level)
                guard !words.isEmpty else { return .skip }
                guard let data = TextLayer.write(words, on: page) else { throw ScanError.render }
                return .pages([data])
            }
        case .split:
            let known = pages.map { splitter.cuts.known($0) }
            _start(tool, pages) { position, page in
                guard let cut = known[position] ?? ContentDetector.splitCut(of: page) else { return .skip }
                let halves = PageEdits.split(page, at: cut)
                guard halves.count == 2 else { throw ScanError.split }
                return .pages(halves)
            }
        case .crop:
            let known = pages.map { content.known($0) }
            _start(tool, pages) { position, page in
                (known[position] ?? ContentDetector.contentRect(of: page)).map { .crop($0) } ?? .skip
            }
        case .margins:
            let known = pages.map { content.known($0) }, color = clearer.fill
            _start(tool, pages) { position, page in
                guard PageImages.dominant(on: page) != nil else { throw ScanError.notImage }
                guard let rect = known[position] ?? ContentDetector.contentRect(of: page) else { return .skip }
                return PageEdits.clearMargins(page, keeping: rect, color: color).map { .pages([$0]) } ?? .skip
            }
        case .enhance:
            let settings = enhance, sources = pages.map(\.dataRepresentation)
            _start(tool, pages) { position, _ in
                guard let source = sources[position], let scan = ScanEnhance.enhance(source, settings: settings) else { return .skip }
                return ScanEnhance.page(source, with: scan).map { .pages([$0]) } ?? .skip
            }
        }
    }

    private func _start(_ tool: ScanTool, _ pages: [PDFPage], work: @escaping @Sendable (CGPDFPage) async throws -> ScanJob.Outcome) {
        _start(tool, pages) { _, page in try await work(page) }
    }

    private func _start(_ tool: ScanTool, _ pages: [PDFPage], work: @escaping @Sendable (Int, CGPDFPage) async throws -> ScanJob.Outcome) {
        guard let editor, job == nil, !pages.isEmpty, let data = editor.document.dataRepresentation() else { return }
        let job = ScanJob(total: pages.count)
        self.job = job
        job.task = Task {
            let results = await ScanJob.process(data, pages: pages.map { editor.document.index(for: $0) }, work: work) { count in
                await job.advance(count)
            }
            if !Task.isCancelled {
                job.finish()
                await Task.yield()
                _apply(tool, zip(pages, results))
            }
            self.job = nil
        }
    }

    private func _apply(_ tool: ScanTool, _ results: Zip2Sequence<[PDFPage], [Result<ScanJob.Outcome, Error>]>) {
        guard let editor else { return }
        var swaps: [(old: PDFPage, new: [PDFPage])] = []
        var crops: [(page: PDFPage, rect: CGRect)] = []
        var failure: Error?
        for (page, result) in results where page.document === editor.document {
            switch result {
            case let .success(.pages(data)):
                let new = data.compactMap { PDFDocument(data: $0)?.page(at: 0) }
                new.forEach { $0.rotation = page.rotation }
                swaps.append((page, new))
            case let .success(.crop(rect)):
                crops.append((page, rect))
            case .success(.skip):
                break
            case let .failure(error):
                failure = failure ?? error
            }
        }
        if !swaps.isEmpty {
            editor.replacePages(swaps, name: tool.name)
            if tool == .enhance { enhancer.done(swaps.flatMap(\.new)) }
        }
        if let first = crops.first {
            let before = crops.map { ($0.page, $0.page.bounds(for: .cropBox)) }
            editor.perform(tool.name, on: editor.document.index(for: first.page), change: { editor in
                crops.forEach { $0.page.setBounds($0.rect, for: .cropBox) }
                editor.contentChanged.send()
            }, revert: { editor in
                before.forEach { $0.0.setBounds($0.1, for: .cropBox) }
                editor.contentChanged.send()
            })
        }
        if let failure {
            notice = failure.localizedDescription
        }
    }
}
