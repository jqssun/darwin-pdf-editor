import CoreGraphics
import Foundation

enum RedactStyle: Int, CaseIterable {
    case blackout = 1
    case erase = 2
}

enum Redactor {
    static func redact(_ content: PageContent, areas: [CGRect], style: RedactStyle, text: Bool = false) throws -> Data? {
        var builder = PageBuilder(content)
        let hits = content.glyphs.filter { glyph in
            areas.contains { text ? $0.contains(CGPoint(x: glyph.bounds.midX, y: glyph.bounds.midY)) : _overlaps($0, glyph.bounds) }
        }
        builder.remove(hits)
        var boxes = runs(hits)
        var vector = false
        for paint in content.paints where areas.contains(where: { _overlaps($0, paint.bounds) }) {
            vector = true
            _remove(paint, areas: areas, content: content, builder: &builder)
        }
        let last = hits.map { _order($0.key.op) }.max()
        for image in content.images where areas.contains(where: { _overlaps($0, image.frame) }) {
            if text, last.map({ _order(image.key) < $0 }) ?? true { continue }
            guard let burned = _burn(image, areas: areas, style: style, content: content, builder: &builder) else { continue }
            builder.images[image.key] = burned
            boxes += areas.map { $0.intersection(image.frame) }.filter { !$0.isNull && !$0.isEmpty }.map(_corners)
        }
        guard !builder.isEmpty else { return nil }
        if vector { boxes += areas.map(_corners) }
        if style == .blackout { builder.appended = blackout(boxes) }
        return try builder.build()
    }

    static func blackout(_ boxes: [[CGPoint]]) -> Data {
        var out = "q\n0 g\n"
        for box in boxes {
            out += _path(box) + "\n"
        }
        out += "f\nQ\n"
        return Data(out.utf8)
    }

    static func runs(_ glyphs: [ContentGlyph]) -> [[CGPoint]] {
        var out: [[CGPoint]] = []
        var run: [ContentGlyph] = []
        func flush() {
            guard let first = run.first else { return }
            let turn = CGAffineTransform(rotationAngle: -first.angle)
            let box = run.flatMap(\.quad).map { $0.applying(turn) }.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
            out.append(_corners(box).map { $0.applying(turn.inverted()) })
            run = []
        }
        for glyph in glyphs {
            if let last = run.last {
                let end = CGPoint(x: last.origin.x + cos(last.angle) * last.advance, y: last.origin.y + sin(last.angle) * last.advance)
                if abs(last.angle - glyph.angle) > 0.01 || hypot(end.x - glyph.origin.x, end.y - glyph.origin.y) > last
                    .size * 0.6 { flush() }
            }
            run.append(glyph)
        }
        flush()
        return out
    }

    private static func _overlaps(_ area: CGRect, _ bounds: CGRect) -> Bool {
        let common = area.intersection(bounds)
        return !common.isNull && (common.width > 0.01 || bounds.width < 0.01) && (common.height > 0.01 || bounds.height < 0.01)
    }

    private static func _order(_ key: OpKey) -> Int {
        key.usage.first ?? key.op
    }

    private static func _corners(_ rect: CGRect) -> [CGPoint] {
        [
            CGPoint(x: rect.minX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.maxY),
            CGPoint(x: rect.minX, y: rect.maxY)
        ]
    }

    private static func _remove(_ paint: ContentPaint, areas: [CGRect], content: PageContent, builder: inout PageBuilder) {
        guard let first = paint.ops.first, let last = paint.ops.last else { return }
        let size = max(paint.bounds.width, 0.01) * max(paint.bounds.height, 0.01)
        let covered = areas.map { area -> CGFloat in
            let common = area.intersection(paint.bounds)
            return common.isNull ? 0 : max(common.width, 0.01) * max(common.height, 0.01)
        }.reduce(0, +)
        switch paint.kind {
        case .inlineImage:
            builder.dropped.insert(first)
        case _ where paint.clips:
            builder.replaced[last] = Data("n".utf8)
        case _ where covered >= size / 2:
            builder.dropped.formUnion(paint.ops)
        default:
            let back = paint.ctm.inverted()
            var clip = _path(_corners(content.mediaBox.insetBy(dx: -1, dy: -1)).map { $0.applying(back) })
            for area in areas {
                clip += _path(_corners(area).map { $0.applying(back) })
            }
            builder.replaced[first] = Data("q \(clip)W* n\n".utf8) + content.bytes(first)
            builder.replaced[last] = (builder.replaced[last] ?? content.bytes(last)) + Data("\nQ".utf8)
        }
    }

    private static func _path(_ points: [CGPoint]) -> String {
        let steps = points.enumerated().map { "\(PDFValue.format($1.x)) \(PDFValue.format($1.y)) \($0 == 0 ? "m" : "l")" }
        return steps.joined(separator: " ") + " h "
    }

    private static func _burn(
        _ image: ContentImage,
        areas: [CGRect],
        style: RedactStyle,
        content: PageContent,
        builder: inout PageBuilder
    ) -> PDFValue? {
        guard let canvas = ImageCodec.render(image.ref, reader: content.reader, mask: image.isMask) else { return nil }
        let toPixels = image.ctm.inverted().concatenating(CGAffineTransform(scaleX: CGFloat(canvas.width), y: CGFloat(canvas.height)))
        canvas.setFillColor(CGColor(gray: image.isMask || style == .erase ? 1 : 0, alpha: 1))
        for area in areas where _overlaps(area, image.frame) {
            let points = _corners(area).map { $0.applying(toPixels) }
            canvas.beginPath()
            canvas.addLines(between: points)
            canvas.closePath()
            canvas.fillPath()
        }
        return image.isMask ? ImageCodec.mask(canvas, into: &builder) : ImageCodec.xobject(canvas, into: &builder)
    }
}
