import CoreText
#if os(macOS)
import AppKit
#else
import UIKit
#endif

enum MeasureKind: CaseIterable {
    case distance, area, perimeter

    init?(_ annot: Annot) {
        guard let kind = Self.allCases.first(where: { $0.subtype == annot.subtype && $0.intent == annot.intent }) else { return nil }
        self = kind
    }

    var subtype: String {
        switch self {
        case .distance: "Line"
        case .area: "Polygon"
        case .perimeter: "PolyLine"
        }
    }

    var intent: String {
        subtype + "Dimension"
    }

    var name: String {
        switch self {
        case .distance: String(localized: "Distance")
        case .area: String(localized: "Area")
        case .perimeter: String(localized: "Perimeter")
        }
    }

    var tint: RGBA {
        switch self {
        case .distance: RGBA(0.91 * 255, 0.2 * 255, 0.18 * 255)
        case .area: RGBA(0.12 * 255, 0.47 * 255, 0.9 * 255)
        case .perimeter: RGBA(0.6 * 255, 0.3 * 255, 0.85 * 255)
        }
    }

    var width: CGFloat {
        self == .distance ? 1.5 : 3
    }

    var leader: CGFloat {
        2 * width
    }

    var minimum: Int {
        self == .area ? 3 : 2
    }

    func interior(_ color: RGBA) -> RGBA? {
        self == .area ? color.with(alpha: color.a * 0.2) : nil
    }
}

@MainActor
enum MeasureArt {
    static func isMeasurement(_ annot: Annot) -> Bool {
        MeasureKind(annot) != nil
    }

    static func drawer(for annot: Annot) -> ((CGContext) -> Void)? {
        _figure(annot)?.draw
    }

    static func make(_ kind: MeasureKind, _ points: [CGPoint], in doc: Doc) -> Annot {
        let annot = Annot.make(kind.subtype, rect: CGRect(bounding: points), in: doc, author: AnnotationsSettings.shared.author)
        annot.intent = kind.intent
        annot.stroke = kind.tint
        annot.setBorder(width: kind.width)
        if kind == .distance {
            annot.line = (points[0], points[1])
            annot.endings = ("ClosedArrow", "ClosedArrow")
            annot.fill = kind.tint
            annot["LL"] = .real(kind.leader)
            annot["LLE"] = .real(kind.leader)
            annot["Cap"] = .bool(true)
        } else {
            annot.vertices = points
            if kind == .area { annot.fill = kind.interior(kind.tint) }
        }
        return annot
    }

    static func update(_ annot: Annot, format: MeasureFormat) {
        annot["Measure"] = format.measure
        _fit(annot, format: format)
    }

    static func remeasure(_ annot: Annot) {
        _fit(annot, format: format(of: annot))
    }

    static func format(of annot: Annot) -> MeasureFormat? {
        MeasureFormat(annot.value("Measure"), in: annot.store)
    }

    static func anchors(_ annot: Annot) -> [CGPoint] {
        (annot.line.map { [$0.start, $0.end] } ?? []) + annot.vertices
    }

    nonisolated static func area(_ vertices: [CGPoint]) -> Double {
        guard vertices.count > 2 else { return 0 }
        let sum = vertices.indices.reduce(0.0) { sum, i in
            let (a, b) = (vertices[i], vertices[(i + 1) % vertices.count])
            return sum + Double(a.x * b.y - b.x * a.y)
        }
        return abs(sum) * 0.5
    }

    nonisolated static func perimeter(_ vertices: [CGPoint]) -> Double {
        zip(vertices, vertices.dropFirst()).reduce(0.0) { $0 + Double($1.0.distance(to: $1.1)) }
    }

    static func preview(from: CGPoint, to: CGPoint, caption: String, rotation: Int, in context: CGContext) {
        let kind = MeasureKind.distance
        Dimension(
            from: from,
            to: to,
            leaders: Leaders(ll: kind.leader, lle: kind.leader),
            width: kind.width,
            caption: MeasureCaption(caption, color: kind.tint.platform),
            rotation: rotation,
            stroke: kind.tint,
            fill: kind.tint
        )
        .draw(in: context)
    }

    static func preview(_ kind: MeasureKind, vertices: [CGPoint], in context: CGContext) {
        Contour(
            vertices: vertices,
            closed: false,
            width: kind.width,
            caption: nil,
            rotation: 0,
            crop: nil,
            stroke: kind.tint,
            fill: kind.interior(kind.tint)
        )
        .draw(in: context)
    }

    private static func _fit(_ annot: Annot, format: MeasureFormat?) {
        guard let kind = MeasureKind(annot) else { return }
        if let format {
            annot.contents = switch kind {
            case .distance: annot.line.map { format.length($0.start.distance(to: $0.end), units: false) }
            case .area: format.area(area(annot.vertices))
            case .perimeter: format.length(perimeter(annot.vertices))
            }
        }
        guard let figure = _figure(annot) else { return }
        annot.rect = figure.frame
        annot["CP"] = figure.inline ? nil : .name("Top")
    }

    private static func _figure(_ annot: Annot) -> (frame: CGRect, draw: (CGContext) -> Void, inline: Bool)? {
        guard let kind = MeasureKind(annot) else { return nil }
        // missing c falls back to tool tint
        let stroke = annot.stroke ?? kind.tint
        let rotation = annot.page?.rotation ?? 0
        if kind == .distance {
            guard let line = annot.line else { return nil }
            let figure = Dimension(
                from: line.start,
                to: line.end,
                leaders: Leaders(annot),
                width: annot.borderWidth,
                caption: annot.value("Cap") == .bool(true) ? MeasureCaption(annot.contents, color: stroke.platform) : nil,
                rotation: rotation,
                stroke: stroke,
                fill: annot.fill
            )
            return (figure.frame, figure.draw, figure.inline)
        }
        let figure = Contour(
            vertices: annot.vertices,
            closed: kind == .area,
            width: annot.borderWidth,
            caption: MeasureCaption(annot.contents, color: stroke.platform),
            rotation: rotation,
            crop: annot.page?.cropBox,
            stroke: stroke,
            fill: kind == .area ? annot.fill : nil
        )
        return (figure.frame, figure.draw, true)
    }
}

struct MeasureCaption {
    let line: CTLine
    let width: CGFloat
    let ascent: CGFloat
    let descent: CGFloat

    init?(_ text: String?, color: PlatformColor) {
        guard let text, !text.isEmpty else { return nil }
        line = FreeTextLayout.line(text, font: .standard, color: color)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))
        self.ascent = ascent
        self.descent = descent
    }

    var height: CGFloat {
        ascent + descent
    }

    static func flip(_ angle: CGFloat, rotation: Int) -> CGFloat {
        cos(angle - CGFloat(rotation) * .pi / 180) < -0.0001 ? .pi : 0
    }

    func box(pill: Bool) -> CGRect {
        let rect = CGRect(x: -width / 2, y: -height / 2, width: width, height: height)
        return pill ? rect.insetBy(dx: -5, dy: -3) : rect
    }

    func frame(at center: CGPoint, angle: CGFloat, pill: Bool) -> CGRect {
        box(pill: pill).applying(CGAffineTransform(rotationAngle: angle)).offsetBy(dx: center.x, dy: center.y)
    }

    func draw(at center: CGPoint, angle: CGFloat, pill: Bool, in context: CGContext) {
        context.saveGState()
        context.translateBy(x: center.x, y: center.y)
        context.rotate(by: angle)
        if pill {
            context.addPath(CGPath(roundedRect: box(pill: true), cornerWidth: 4, cornerHeight: 4, transform: nil))
            context.setFillColor(CGColor(gray: 1, alpha: 0.9))
            context.fillPath()
        }
        context.textMatrix = .identity
        context.textPosition = CGPoint(x: -width / 2, y: (descent - ascent) / 2)
        CTLineDraw(line, context)
        context.restoreGState()
    }
}

private struct Dimension {
    let from: CGPoint
    let to: CGPoint
    let leaders: Leaders
    let width: CGFloat
    let caption: MeasureCaption?
    let rotation: Int
    let stroke: RGBA
    let fill: RGBA?

    private var length: CGFloat {
        from.distance(to: to)
    }

    private var angle: CGFloat {
        atan2(to.y - from.y, to.x - from.x)
    }

    private var place: CGAffineTransform {
        CGAffineTransform(translationX: from.x, y: from.y).rotated(by: angle)
    }

    private var arrow: CGFloat {
        6 * width
    }

    var inline: Bool {
        guard let caption else { return true }
        return length - (4 * width + caption.width) > 2 * arrow
    }

    private var level: CGFloat {
        leaders.level
    }

    private var center: CGPoint {
        CGPoint(x: length / 2, y: inline ? level : level + leaders.side * ((caption?.height ?? 0) / 2 + width + 2))
    }

    private var flip: CGFloat {
        MeasureCaption.flip(angle, rotation: rotation)
    }

    private var arrows: [[CGPoint]] {
        let body = inline ? arrow : -arrow
        return [(0, body), (length, -body)].map { tip, body in
            [CGPoint(x: tip, y: level), CGPoint(x: tip + body, y: level + 2 * width), CGPoint(x: tip + body, y: level - 2 * width)]
        }
    }

    private var segments: [(CGFloat, CGFloat)] {
        guard inline, let caption else { return [(0, length)] }
        let gap = caption.width / 2 + width
        return [(0, length / 2 - gap), (length / 2 + gap, length)]
    }

    var frame: CGRect {
        let local = arrows.flatMap(\.self) + [
            CGPoint(x: 0, y: leaders.base),
            CGPoint(x: length, y: leaders.base),
            CGPoint(x: 0, y: leaders.reach),
            CGPoint(x: length, y: leaders.reach)
        ]
        var rect = CGRect(bounding: local.map { $0.applying(place) })
        if let caption {
            rect = rect.union(caption.frame(at: center.applying(place), angle: angle + flip, pill: false))
        }
        return rect.insetBy(dx: -width, dy: -width)
    }

    func draw(in context: CGContext) {
        context.saveGState()
        context.concatenate(place)
        context.setStrokeColor(stroke.cg)
        context.setLineWidth(width)
        leaders.add(to: context, length: length)
        for (start, end) in segments where end > start {
            context.move(to: CGPoint(x: start, y: level))
            context.addLine(to: CGPoint(x: end, y: level))
        }
        context.strokePath()
        for triangle in arrows {
            context.addLines(between: triangle)
            context.closePath()
        }
        if let fill {
            context.setFillColor(fill.cg)
            context.fillPath()
        } else {
            context.strokePath()
        }
        caption?.draw(at: center, angle: flip, pill: false, in: context)
        context.restoreGState()
    }
}

private struct Contour {
    let vertices: [CGPoint]
    let closed: Bool
    let width: CGFloat
    let caption: MeasureCaption?
    let rotation: Int
    let crop: CGRect?
    let stroke: RGBA
    let fill: RGBA?

    private var angle: CGFloat {
        CGFloat(rotation) * .pi / 180
    }

    private var center: CGPoint? {
        guard let caption, let last = vertices.last else { return nil }
        var center: CGPoint
        if closed {
            let count = CGFloat(vertices.count)
            center = CGPoint(x: vertices.map(\.x).reduce(0, +) / count, y: vertices.map(\.y).reduce(0, +) / count)
        } else {
            let previous = vertices.count > 1 ? vertices[vertices.count - 2] : last
            let screen = CGAffineTransform(rotationAngle: -angle)
            let heading = CGPoint(x: last.x - previous.x, y: last.y - previous.y).applying(screen)
            let box = caption.box(pill: true)
            let offset = CGPoint(
                x: (heading.x >= 0 ? 1 : -1) * (5 + width / 2 + box.width / 2),
                y: (heading.y >= 0 ? 1 : -1) * (3 + width / 2 + box.height / 2)
            ).applying(screen.inverted())
            center = CGPoint(x: last.x + offset.x, y: last.y + offset.y)
        }
        if let crop {
            let frame = caption.frame(at: center, angle: angle, pill: true)
            center.x += max(crop.minX - frame.minX, 0) + min(crop.maxX - frame.maxX, 0)
            center.y += max(crop.minY - frame.minY, 0) + min(crop.maxY - frame.maxY, 0)
        }
        return center
    }

    var frame: CGRect {
        var rect = CGRect(bounding: vertices).insetBy(dx: -(width / 2 + 1), dy: -(width / 2 + 1))
        if let caption, let center {
            rect = rect.union(caption.frame(at: center, angle: angle, pill: true))
        }
        return rect
    }

    func draw(in context: CGContext) {
        guard vertices.count > 1 else { return }
        context.saveGState()
        context.setLineWidth(width)
        context.setLineJoin(.round)
        context.setLineCap(.round)
        context.setStrokeColor(stroke.cg)
        if let fill { context.setFillColor(fill.cg) }
        context.addLines(between: vertices)
        if closed { context.closePath() }
        context.drawPath(using: fill == nil ? .stroke : .fillStroke)
        context.restoreGState()
        if let caption, let center {
            caption.draw(at: center, angle: angle, pill: true, in: context)
        }
    }
}
