import AppKit
import PDFKit

@MainActor
struct LinkTarget {
    enum Action {
        case annot(Annot)
        case url(URL)
    }

    let page: Page
    let rects: [CGRect]
    let action: Action

    init(page: Page, rects: [CGRect], action: Action) {
        self.page = page
        self.rects = rects
        self.action = action
    }

    init?(_ link: Annot) {
        guard link.subtype == "Link", let page = link.page else { return nil }
        self.init(page: page, rects: [link.rect], action: .annot(link))
    }

    var mode: String? {
        if case let .annot(link) = action { link.value("H").name } else { nil }
    }

    func contains(_ hit: PageHit) -> Bool {
        page == hit.page && rects.contains { $0.contains(hit.point) }
    }

    var highlight: CGPath {
        let boxed = if case let .annot(link) = action { link.dict["Border"] != nil } else { false }
        return _path { boxed ? CGPath(rect: $0, transform: nil) : AnnotationHit.pill($0) }
    }

    var outline: CGPath {
        _path { AnnotationHit.pill($0.insetBy(dx: 0.5, dy: 0.5)) }
    }

    func follow(editor: DocumentEditor) {
        switch action {
        case let .annot(link): editor.follow(link)
        case let .url(url): NSWorkspace.shared.open(url)
        }
    }

    private func _path(_ shape: (CGRect) -> CGPath) -> CGPath {
        rects.reduce(into: CGMutablePath()) { $0.addPath(shape($1)) }
    }
}

@MainActor
final class TextLinks {
    private struct Match {
        let url: URL
        let rects: [CGRect]
    }

    private static let queue = DispatchQueue(label: "PDFEditor.links")
    private var found: [Int: [LinkTarget]] = [:]
    private var generation = 0

    func target(at hit: PageHit, editor: DocumentEditor) -> LinkTarget? {
        guard let links = found[hit.index] else {
            _scan(hit.index, editor: editor)
            return nil
        }
        return links.first { $0.contains(hit) }
    }

    func reset() {
        found = [:]
        generation += 1
    }

    private func _scan(_ index: Int, editor: DocumentEditor) {
        found[index] = []
        guard let text = editor.textPage(at: index) else { return }
        nonisolated(unsafe) let page = text
        let generation = generation
        Self.queue.async {
            let matches = Self._detect(on: page, index: index)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self._adopt(matches, on: index, generation: generation, editor: editor) }
            }
        }
    }

    private func _adopt(_ matches: [Match], on index: Int, generation: Int, editor: DocumentEditor) {
        guard generation == self.generation, let page = editor.doc.page(at: index) else { return }
        found[index] = matches.compactMap { match in
            let bounds = match.rects.reduce(CGRect.null) { $0.union($1) }
            let covered = AnnotationHit.top(on: page, at: CGPoint(x: bounds.midX, y: bounds.midY))?.subtype == "Link"
            return covered ? nil : LinkTarget(page: page, rects: match.rects, action: .url(match.url))
        }
    }

    private nonisolated static func _detect(on page: PDFPage, index: Int) -> [Match] {
        let types: NSTextCheckingResult.CheckingType = [.link, .phoneNumber]
        guard let text = page.string, let detector = try? NSDataDetector(types: types.rawValue) else { return [] }
        return detector.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)).compactMap { result in
            let url = result.url ?? result.phoneNumber.flatMap { number in URL(string: "tel:" + number.filter { !$0.isWhitespace }) }
            guard let url, let rects = page.selection(for: result.range)?.lineRects(at: index), !rects.isEmpty else { return nil }
            return Match(url: url, rects: rects)
        }
    }
}
