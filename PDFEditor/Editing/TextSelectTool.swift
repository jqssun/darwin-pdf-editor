import PDFKit

@MainActor
final class TextSelectTool: PageTool {
    private enum Unit {
        case character, word, line, box
    }

    private(set) var selection: PDFSelection?
    private(set) var spans: [Int: [NSRange]] = [:]
    #if os(iOS)
    private var layouts: [ObjectIdentifier: TextLayout] = [:]
    #endif
    private var anchor: (index: Int, point: CGPoint)?
    private var unit = Unit.character
    private var base: PDFSelection?
    private lazy var box = MarqueeBox()

    var cursor: Cursor {
        .iBeam
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        anchor = (hit.index, hit.point)
        base = nil
        unit = .character
        if hit.event.modifierFlags.contains(.option) {
            unit = .box
        } else if hit.event.clickCount == 2 {
            unit = .word
        } else if hit.event.clickCount == 3 {
            unit = .line
        } else if hit.event.modifierFlags.contains(.shift), let selection, let start = selection.start {
            anchor = start
            base = selection
        }
        _track(hit, editor: editor)
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {
        _track(hit, editor: editor)
        guard unit == .box, let anchor, let rect = _box(hit, editor: editor) else { return }
        editor.host?.host(box, over: rect, page: anchor.index)
    }

    func end(_ hit: PageHit, editor: DocumentEditor) {
        anchor = nil
        base = nil
        editor.host?.unhost(box)
    }

    func drawMarks(on page: Page, zoom: CGFloat, active: Bool, in context: CGContext) {
        #if os(macOS)
        guard selection != nil else { return }
        context.setFillColor((active ? PlatformColor.selectedTextBackground : .unemphasizedSelectedTextBackgroundColor).light)
        context.fill(rects(on: page))
        #endif
    }

    func draws(_ layer: ToolLayer, on page: Page) -> Bool {
        #if os(macOS)
        layer == .marks && page.index.map { selection?.indices.contains($0) == true } == true
        #else
        false
        #endif
    }

    func rects(on page: Page) -> [CGRect] {
        guard let selection, let index = page.index else { return [] }
        #if os(macOS)
        return selection.lineRects(at: index)
        #else
        guard let text = selection.pages.first(where: { $0.document?.index(for: $0) == index }) else { return [] }
        let layout = layout(text, page: page)
        return spans[index, default: []].flatMap(layout.rects).map(TextLayout.flip)
        #endif
    }

    #if os(iOS)
    func layout(_ text: PDFPage, page: Page) -> TextLayout {
        let key = ObjectIdentifier(text)
        if let found = layouts[key], found.page === text { return found }
        let made = TextLayout(text, content: try? PageContent(page: page))
        layouts = layouts.filter { $0.value.page != nil }
        layouts[key] = made
        return made
    }

    func word(at hit: PageHit, editor: DocumentEditor) -> PDFSelection? {
        guard let text = editor.textPage(at: hit.index), let range = layout(text, page: hit.page).word(at: TextLayout.flip(hit.point)) else { return nil }
        return text.selection(for: range)
    }
    #endif

    func deactivate(editor: DocumentEditor) {
        select(nil, editor: editor)
    }

    func contains(_ hit: PageHit) -> Bool {
        rects(on: hit.page).contains { $0.contains(hit.point) }
    }

    func selectWord(_ hit: PageHit, editor: DocumentEditor) {
        select(editor.textPage(at: hit.index)?.selectionForWord(at: hit.point), editor: editor)
    }

    func selectAll(editor: DocumentEditor) {
        select(editor.text.selectionForEntireDocument, editor: editor)
    }

    func copy() {
        if let text = selection?.string { Clipboard.general.write(text) }
    }

    private func _track(_ hit: PageHit, editor: DocumentEditor) {
        guard let anchor, let from = editor.textPage(at: anchor.index) else { return }
        if unit == .box {
            select(_box(hit, editor: editor).flatMap(from.selection(for:)), editor: editor)
        } else if let to = editor.textPage(at: hit.index) {
            let range = _range(from: from, at: anchor.point, to: to, at: hit.point, in: editor.text)
            let found = [range, base].compactMap(\.self)
            found.dropFirst().forEach { found[0].add($0) }
            select(found.first, editor: editor)
        }
    }

    private func _box(_ hit: PageHit, editor: DocumentEditor) -> CGRect? {
        guard let anchor else { return nil }
        return CGRect(corners: anchor.point, editor.host?.point(of: hit.event, on: anchor.index) ?? hit.point)
    }

    private func _range(from: PDFPage, at start: CGPoint, to: PDFPage, at end: CGPoint, in document: PDFDocument) -> PDFSelection? {
        if #available(macOS 15, iOS 18, *) {
            let granularity: PDFSelectionGranularity = switch unit {
            case .word: .word
            case .line: .line
            case .character, .box: .character
            }
            return document.selection(from: from, at: start, to: to, at: end, with: granularity)
        }
        var parts = [document.selection(from: from, at: start, to: to, at: end)]
        switch unit {
        case .word: parts += [from.selectionForWord(at: start), to.selectionForWord(at: end)]
        case .line: parts += [from.selectionForLine(at: start), to.selectionForLine(at: end)]
        case .character, .box: break
        }
        let found = parts.compactMap(\.self)
        found.dropFirst().forEach { found[0].add($0) }
        return found.first
    }

    func select(_ next: PDFSelection?, editor: DocumentEditor) {
        let next = next.flatMap { $0.string?.isEmpty == false ? $0 : nil }
        let found = next?.spans ?? [:]
        guard found != spans else { return }
        let touched = Set(spans.keys).union(found.keys)
        spans = found
        selection = next
        if editor.tool.drawsTextSelection { touched.forEach(editor.redraw(page:)) }
        editor.host?.textSelectionChanged(on: touched)
    }
}

extension DocumentEditor {
    func isText(at hit: PageHit) -> Bool {
        guard let page = textPage(at: hit.index) else { return false }
        let index = page.characterIndex(at: hit.point)
        guard index >= 0, index != NSNotFound, index < page.numberOfCharacters else { return false }
        return page.characterBounds(at: index).insetBy(dx: -1, dy: -1).contains(hit.point)
    }
}

extension PDFSelection {
    var indices: [Int] {
        pages.compactMap { page in page.document?.index(for: page) }
    }

    var spans: [Int: [NSRange]] {
        Dictionary(pages.compactMap { page in
            page.document.map { ($0.index(for: page), (0 ..< numberOfTextRanges(on: page)).map { range(at: $0, on: page) }) }
        }, uniquingKeysWith: +)
    }

    var start: (index: Int, point: CGPoint)? {
        guard let page = pages.first, let index = page.document?.index(for: page),
              let bounds = selectionsByLine().first?.bounds(for: page) else { return nil }
        return (index, CGPoint(x: bounds.midX, y: bounds.midY))
    }

    func lineRects(at index: Int) -> [CGRect] {
        selectionsByLine().flatMap { line in
            line.pages.filter { $0.document?.index(for: $0) == index }.map { line.bounds(for: $0) }
        }
    }

    var lineRects: [Int: [CGRect]] {
        Dictionary(indices.map { ($0, lineRects(at: $0)) }) { first, _ in first }
    }

    func turn(at index: Int) -> Int {
        guard let page = pages.first(where: { $0.document?.index(for: $0) == index }) else { return 0 }
        let rotation = Page.quarter(page.rotation)
        for line in selectionsByLine() {
            let chars = (0 ..< line.numberOfTextRanges(on: page)).flatMap { Range(line.range(at: $0, on: page)) ?? 0 ..< 0 }
            let boxes = chars.lazy.map { page.selection(for: NSRange(location: $0, length: 1))?.bounds(for: page) ?? .zero }
                .filter { !$0.isEmpty }
            guard let first = boxes.first, let last = boxes.last, first != last else { continue }
            let dx = last.midX - first.midX, dy = last.midY - first.midY
            let run = abs(dx) >= abs(dy) ? (dx > 0 ? 0 : 180) : (dy > 0 ? 90 : 270)
            return (run - rotation) % 180 == 0 ? rotation : run
        }
        return rotation
    }
}

final class MarqueeBox: LayerView {
    override init(frame frameRect: CGRect) {
        super.init(frame: frameRect)
        guard let layer = backingLayer else { return }
        layer.borderColor = PlatformColor.black.cgColor
        layer.borderWidth = 1.5
        layer.cornerRadius = 1.5
        layer.zPosition = 800
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }
}
