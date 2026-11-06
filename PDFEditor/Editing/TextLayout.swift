#if os(iOS)
import PDFKit

final class TextLayout {
    struct Glyph {
        let index: Int
        let rect: CGRect
    }

    struct Word {
        let rect: CGRect
        let glyphs: [Glyph]
    }

    struct Line {
        let rect: CGRect
        let words: [Word]
        let glyphs: [Glyph]
    }

    private struct Box {
        let left: CGFloat
        let right: CGFloat
        let top: CGFloat
        let bottom: CGFloat

        init?(_ glyph: ContentGlyph) {
            guard !glyph.vertical, abs(glyph.angle) < .pi / 4 else { return nil }
            let metrics = glyph.font.extent
            let size = glyph.size * metrics.scale
            let base = -glyph.origin.y
            let height = (metrics.ascent - metrics.descent) * size
            left = glyph.origin.x
            right = glyph.origin.x + max(glyph.advance, 0)
            top = base - metrics.ascent * size
            bottom = top + (abs(height) < .ulpOfOne ? 1 : height)
        }

        func holds(_ rect: CGRect) -> Bool {
            (left - 0.5 ... right + 0.5).contains(rect.midX) && (top ... bottom).contains(rect.midY)
        }
    }

    private(set) weak var page: PDFPage?
    let lines: [Line]
    private let right: CGFloat

    init(_ page: PDFPage, content: PageContent?) {
        self.page = page
        let text = (page.string ?? "") as NSString
        let gaps = CharacterSet.whitespacesAndNewlines
        let boxes = content?.glyphs.compactMap(Box.init) ?? []
        lines = (page.selection(for: page.bounds(for: .mediaBox))?.selectionsByLine() ?? []).compactMap { line in
            let spans = (0 ..< line.numberOfTextRanges(on: page)).map { line.range(at: $0, on: page) }
            guard let low = spans.map(\.location).min(), let high = spans.map(NSMaxRange).max(), high > low else { return nil }
            var runs: [[Glyph]] = []
            var run: [Glyph] = []
            for index in low ..< high {
                if index < text.length, Unicode.Scalar(text.character(at: index)).map(gaps.contains) == true {
                    if !run.isEmpty { runs.append(run) }
                    run = []
                    continue
                }
                let rect = Self.flip(page.selection(for: NSRange(location: index, length: 1))?.bounds(for: page) ?? .zero)
                if !rect.isEmpty { run.append(Glyph(index: index, rect: rect)) }
            }
            if !run.isEmpty { runs.append(run) }
            let ink = Self._union(runs.joined().map(\.rect))
            let near = boxes.filter { $0.bottom >= ink.minY && $0.top <= ink.maxY && $0.right >= ink.minX && $0.left <= ink.maxX }
            let words = runs.map { Self._word($0, boxes: near) }
            return words.isEmpty ? nil : Line(rect: Self._union(words.map(\.rect)), words: words, glyphs: words.flatMap(\.glyphs))
        }
        right = lines.map(\.rect.maxX).max() ?? 0
    }

    static func flip(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: -rect.maxY, width: rect.width, height: rect.height)
    }

    static func flip(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x, y: -point.y)
    }

    func rects(_ range: NSRange) -> [CGRect] {
        lines.compactMap { line in
            guard let first = line.glyphs.first(where: { $0.index >= range.location }),
                  let last = line.glyphs.last(where: { $0.index < NSMaxRange(range) }), last.rect.maxX > first.rect.minX
            else { return nil }
            return CGRect(x: first.rect.minX, y: line.rect.minY, width: last.rect.maxX - first.rect.minX, height: line.rect.height)
        }
    }

    func word(at point: CGPoint) -> NSRange? {
        for line in lines {
            guard let word = line.words.first(where: { $0.rect.contains(point) }), let first = word.glyphs.first,
                  let last = word.glyphs.last else { continue }
            return NSRange(location: first.index, length: last.index + 1 - first.index)
        }
        return nil
    }

    func caret(_ index: Int, end: Bool) -> CGRect? {
        for line in end ? lines.reversed() : lines {
            let glyph = end ? line.glyphs.last { $0.index < index } : line.glyphs.first { $0.index >= index }
            if let glyph { return CGRect(x: glyph.rect.minX, y: line.rect.minY, width: glyph.rect.width, height: line.rect.height) }
        }
        return nil
    }

    func start(at point: CGPoint) -> Int? {
        let near = { (rect: CGRect) in rect.maxX > point.x - 0.001 && rect.maxY > point.y - 0.001 }
        let line = Self._nearest(lines, to: point, near: near, rect: \.rect) { $0 }
        return line.flatMap { line in
            Self._nearest(line.words, to: point, near: near, rect: \.rect) { word in
                word.glyphs.first { near($0.rect) && $0.rect.maxX - point.x >= 0.1 * $0.rect.width }?.index
            }
        }
    }

    func end(at point: CGPoint) -> Int? {
        let near = { (rect: CGRect) in rect.minX < point.x + 0.001 && rect.minY < point.y + 0.001 }
        let line = Self._nearest(lines, to: point, near: near, rect: { $0.rect.insetBy(dx: -max(0, self.right - $0.rect.maxX), dy: 0) }) { $0 }
        return line.flatMap { line in
            Self._nearest(line.words, to: point, near: near, rect: \.rect) { word in
                word.glyphs.last { near($0.rect) && point.x - $0.rect.minX >= 0.1 * $0.rect.width }.map { $0.index + 1 }
            }
        }
    }

    private static func _word(_ ink: [Glyph], boxes: [Box]) -> Word {
        let first = ink[0].rect
        let box = boxes.filter { $0.holds(first) }.min { abs(($0.left + $0.right) / 2 - first.midX) < abs(($1.left + $1.right) / 2 - first.midX) }
        let union = _union(ink.map(\.rect))
        let (top, bottom) = box.map { ($0.top, $0.bottom) } ?? (union.minY, union.maxY)
        let glyphs = ink.indices.map { index in
            let rect = ink[index].rect
            let next = index + 1 < ink.count ? ink[index + 1].rect.minX : rect.maxX
            let edge = next > rect.minX ? next : rect.maxX
            return Glyph(index: ink[index].index, rect: CGRect(x: rect.minX, y: top, width: edge - rect.minX, height: bottom - top))
        }
        return Word(rect: _union(glyphs.map(\.rect)), glyphs: glyphs)
    }

    private static func _nearest<T, R>(
        _ items: [T],
        to point: CGPoint,
        near: (CGRect) -> Bool,
        rect: (T) -> CGRect,
        resolve: (T) -> R?
    ) -> R? {
        var best: (found: R, distance: CGFloat)?
        for item in items {
            let frame = rect(item)
            let distance = frame.contains(point) ? 0 : near(frame) ? _gap(point, frame) : .greatestFiniteMagnitude
            guard distance < best?.distance ?? .greatestFiniteMagnitude, let found = resolve(item) else { continue }
            best = (found, distance)
        }
        return best?.found
    }

    private static func _gap(_ point: CGPoint, _ rect: CGRect) -> CGFloat {
        hypot(max(rect.minX - point.x, 0, point.x - rect.maxX), max(rect.minY - point.y, 0, point.y - rect.maxY))
    }

    private static func _union(_ rects: [CGRect]) -> CGRect {
        rects.reduce(.null) { $0.union($1) }
    }
}
#endif
