import AppKit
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

    var lanes: Int {
        self == .recognize ? 2 : 5
    }
}

enum PageRange: String {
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
    typealias Work = @Sendable (Int, Data, CGPDFPage) throws -> Outcome

    enum Outcome {
        case layer(TextLayer)
        case area(CGRect)
        case cut(CGFloat)
        case scan(EnhancedScan)
        case skip
    }

    let total: Int
    @Published private(set) var done = 0
    @Published private(set) var finishing = false
    @Published private(set) var cancelled = false
    private let queue = OperationQueue()
    private var results: [Result<Outcome, Error>]
    private var waiter: CheckedContinuation<[Result<Outcome, Error>]?, Never>?

    init(total: Int, lanes: Int) {
        self.total = total
        results = Array(repeating: .success(.skip), count: total)
        queue.maxConcurrentOperationCount = lanes
    }

    func cancel() {
        cancelled = true
        queue.cancelAllOperations()
        _resume(nil)
    }

    fileprivate func run(_ sources: [Data], work: @escaping Work) async -> [Result<Outcome, Error>]? {
        await withCheckedContinuation { waiter in
            self.waiter = waiter
            for (position, source) in sources.enumerated() {
                queue.addOperation { [weak self] in
                    let result = Result {
                        guard let page = PageRaster.open(source) else { throw ScanError.content }
                        return try work(position, source, page)
                    }
                    Task { @MainActor in self?._record(result, at: position) }
                }
            }
        }
    }

    fileprivate func finish() {
        finishing = true
    }

    private func _record(_ result: Result<Outcome, Error>, at position: Int) {
        guard waiter != nil else { return }
        results[position] = result
        done += 1
        if done == total { _resume(results) }
    }

    private func _resume(_ value: [Result<Outcome, Error>]?) {
        waiter?.resume(returning: value)
        waiter = nil
    }
}

enum ScanError: LocalizedError {
    case content
    case recognize
    case render
    case notImage

    var errorDescription: String? {
        switch self {
        case .content: String(localized: "Couldn’t extract content image.")
        case .recognize: String(localized: "Couldn’t recognize text.")
        case .render: String(localized: "Failed to render text recognition results to PDF.")
        case .notImage: String(localized: "Margins can’t be cleared because the page is not an image.")
        }
    }
}

@MainActor
final class ScanSession: ObservableObject, EditorSession {
    static let mode = EditorMode.scan
    static let languagesKey = "PDFEditor.scan.languages"
    static let levelKey = "PDFEditor.scan.ocrLevel"
    static let rangeKey = "PDFEditor.scan.pages"

    unowned let editor: DocumentEditor
    let recognizer: RecognizeTool
    let content: PageAnalysis<CGRect>
    let cropper: ContentTool
    let clearer: ContentTool
    let splitter: SplitTool
    let enhancer: EnhanceTool
    @Published private(set) var job: ScanJob? {
        didSet { _redrawAll() }
    }

    @Published var notice: String?
    @Published var enhance = EnhanceSettings() {
        didSet { enhancer.settings = enhance }
    }

    @Published var sizing = false {
        didSet { _resize() }
    }

    @Published var paper = PaperSize.groups[0][0] {
        didSet { _resize() }
    }

    @Published var custom = PaperSize.a4.points ?? .zero {
        didSet { _resize() }
    }

    @Published var fill = RGBA.white {
        didSet { clearer.fill = fill.cg }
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

    init(editor: DocumentEditor) {
        self.editor = editor
        let redraw: (Page) -> Void = { [weak editor] page in
            guard let editor, let index = page.index else { return }
            editor.redraw(page: index)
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
        (0 ..< editor.doc.pageCount).forEach(editor.redraw(page:))
    }

    func page(_ tool: ScanTool) -> PageTool? {
        switch tool {
        case .recognize: recognizer
        case .crop: cropper
        case .margins: clearer
        case .split: splitter
        case .enhance: enhancer
        }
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
        run(tool, pages: indices.compactMap { editor.doc.page(at: $0) })
    }

    func run(_ tool: ScanTool, pages: [Page]) {
        switch tool {
        case .recognize:
            let languages = languages, level = level, frames = pages.map { (box: $0.cropBox, transform: $0.transform) }
            _start(tool, pages) { position, source, page in
                let dpi = max(300, (try? PageContent(data: source))?.scan()?.dpi ?? 0)
                guard let image = PageRaster.render(page, dpi: dpi) else { throw ScanError.content }
                let lines = try TextRecognizer.recognize(image, languages: languages, level: level)
                let frame = frames[position]
                return lines.isEmpty ? .skip : try .layer(TextLayer(lines, box: frame.box, transform: frame.transform))
            }
        case .split:
            let known = pages.map { splitter.cuts.known($0) }
            _start(tool, pages) { position, _, page in
                (known[position] ?? ContentDetector.splitCut(of: page)).map { .cut($0) } ?? .skip
            }
        case .crop:
            let known = pages.map { content.known($0) }
            _start(tool, pages) { position, _, page in
                (known[position] ?? ContentDetector.contentRect(of: page)).map { .area($0) } ?? .skip
            }
        case .margins:
            let known = pages.map { content.known($0) }
            _start(tool, pages) { position, source, page in
                guard (try? PageContent(data: source))?.scan() != nil else { throw ScanError.notImage }
                return (known[position] ?? ContentDetector.contentRect(of: page)).map { .area($0) } ?? .skip
            }
        case .enhance:
            let settings = enhance
            _start(tool, pages) { _, source, _ in
                ScanEnhance.enhance(source, settings: settings).map { .scan($0) } ?? .skip
            }
        }
    }

    private func _start(_ tool: ScanTool, _ pages: [Page], work: @escaping ScanJob.Work) {
        guard job == nil, !pages.isEmpty else { return }
        let sources = pages.map { $0.standalone() }
        let job = ScanJob(total: pages.count, lanes: tool.lanes)
        self.job = job
        Task { [weak self] in
            if let results = await job.run(sources, work: work) {
                job.finish()
                await Task.yield()
                self?._apply(tool, Array(zip(pages, results)))
            }
            self?.job = nil
        }
    }

    private func _apply(_ tool: ScanTool, _ results: [(page: Page, result: Result<ScanJob.Outcome, Error>)]) {
        var failure: Error?
        var enhanced: [Page] = []
        let fill = clearer.fill
        editor.perform(tool.name) {
            for (page, result) in results where page.index != nil {
                do {
                    switch try result.get() {
                    case let .layer(layer):
                        try layer.apply(to: page)
                    case let .area(rect) where tool == .crop:
                        page.setBox("CropBox", to: rect)
                    case let .area(rect):
                        try PageEdits.clearMargins(page, keeping: rect, color: fill)
                    case let .cut(cut):
                        PageEdits.split(page, at: cut)
                    case let .scan(scan):
                        try ScanEnhance.apply(scan, to: page)
                        enhanced.append(page)
                    case .skip:
                        break
                    }
                } catch {
                    failure = failure ?? error
                }
            }
        }
        enhancer.done(enhanced)
        if let failure {
            notice = failure.localizedDescription
        }
    }
}
