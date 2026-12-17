import SwiftUI

enum ScanTool: String, CaseIterable, Identifiable {
    case enhance
    case crop
    case margins
    case split
    case recognize

    var id: Self {
        self
    }

    var title: String {
        switch self {
        case .enhance: String(localized: "Enhance Scan")
        case .crop: String(localized: "Crop")
        case .margins: String(localized: "Clear Margins")
        case .split: String(localized: "Split Pages")
        case .recognize: String(localized: "Recognize Text")
        }
    }

    var action: LocalizedStringKey {
        switch self {
        case .enhance: "Enhance…"
        case .crop: "Crop…"
        case .margins: "Clear Margins…"
        case .split: "Split…"
        case .recognize: "Recognize…"
        }
    }

    var symbol: String {
        switch self {
        case .enhance: "wand.and.stars"
        case .crop: "crop"
        case .margins: "rectangle.dashed"
        case .split: "rectangle.split.2x1"
        case .recognize: "text.viewfinder"
        }
    }

    var lanes: Int {
        self == .recognize ? 2 : 5
    }
}

enum ScanOutcome {
    case layer(TextLayer)
    case area(CGRect)
    case cut(CGFloat)
    case scan(EnhancedScan)
    case skip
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
final class ScanEngine: ObservableObject {
    static let languagesKey = "PDFEditor.scan.languages"
    static let levelKey = "PDFEditor.scan.ocrLevel"

    unowned let editor: DocumentEditor
    let recognizer: RecognizeTool
    let content: PageAnalysis<CGRect>
    let cropper: ContentTool
    let clearer: ContentTool
    let splitter: SplitTool
    let enhancer: EnhanceTool
    @Published private(set) var job: PageJob<ScanOutcome>? {
        didSet { _redrawAll() }
    }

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
            editor.preview(page: index)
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
        recognizer.scan = self
        enhancer.redrawAll = { [weak self] in self?._redrawAll() }
    }

    private func _resize() {
        let size = sizing ? paper.points ?? custom : nil
        if enhance.size != size { enhance.size = size }
    }

    private func _redrawAll() {
        (0 ..< editor.doc.pageCount).forEach { editor.preview(page: $0) }
    }

    func page(_ tool: ScanTool) -> PageTool {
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
        case .split:
            let known = pages.map { splitter.cuts.known($0) }
            _start(tool, pages) { position, _, page in
                (known[position] ?? ContentDetector.splitCut(of: page)).map { .cut($0) } ?? .skip
            }
        case .enhance:
            let settings = enhance
            _start(tool, pages) { _, source, _ in
                ScanEnhance.enhance(source, settings: settings).map { .scan($0) } ?? .skip
            }
        }
    }

    private func _start(_ tool: ScanTool, _ pages: [Page], work: @escaping PageJob<ScanOutcome>.Work) {
        guard job == nil, !pages.isEmpty else { return }
        PageJob
            .start(pages, lanes: tool.lanes, work: work) { [weak self] in self?.job = $0 } apply: { [weak self] in self?._apply(tool, $0) }
    }

    private func _apply(_ tool: ScanTool, _ results: PageJob<ScanOutcome>.Results) {
        var failure: Error?
        var enhanced: [Page] = []
        let fill = clearer.fill
        editor.perform(tool.title) {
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
        guard let failure else { return }
        Task { [editor] in _ = await AlertPanel.show(failure.localizedDescription, on: editor.presenter) }
    }
}
