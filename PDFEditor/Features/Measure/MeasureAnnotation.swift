import AppKit
import PDFKit

private enum Keys {
    static let intent = PDFAnnotationKey(rawValue: "/IT")
    static let measure = PDFAnnotationKey(rawValue: "/Measure")
    static let vertices = PDFAnnotationKey(rawValue: "/Vertices")
    static let copied = ["/IT", "/Measure", "/LL", "/LLE", "/LLO", "/Cap", "/Vertices"].map(PDFAnnotationKey.init)
}

class MeasureAnnotation: PDFAnnotation {
    var format: MeasureFormat?
    fileprivate var fitting = false

    var anchors: [CGPoint] {
        []
    }

    func update(_ format: MeasureFormat) {
        self.format = format
        fitting = true
        contents = _caption(format)
        setValue(format.measure, forAnnotationKey: Keys.measure)
        _fit()
        fitting = false
    }

    static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(b.x - a.x, b.y - a.y)
    }

    static func isMeasurement(_ annotation: PDFAnnotation) -> Bool {
        ["/LineDimension", "/PolygonDimension", "/PolyLineDimension"].contains(annotation.value(forAnnotationKey: Keys.intent) as? String)
    }

    static func wrap(_ old: PDFAnnotation) -> MeasureAnnotation? {
        guard !(old is MeasureAnnotation), isMeasurement(old), let type = old.type else { return nil }
        let wrapped: MeasureAnnotation
        switch type {
        case "Line":
            wrapped = DistanceAnnotation(bounds: old.bounds, forType: .line, withProperties: old.annotationKeyValues)
        case "Polygon", "PolyLine":
            wrapped = PolyMeasureAnnotation(
                bounds: old.bounds,
                forType: PDFAnnotationSubtype(rawValue: "/" + type),
                withProperties: old.annotationKeyValues
            )
        default:
            return nil
        }
        for key in Keys.copied {
            if let value = old.value(forAnnotationKey: key) {
                wrapped.setValue(value, forAnnotationKey: key)
            }
        }
        return wrapped
    }

    fileprivate func _remeasure() {
        guard !fitting, let format else { return }
        contents = _caption(format)
    }

    fileprivate func _caption(_ format: MeasureFormat) -> String {
        ""
    }

    fileprivate func _fit() {}
}

final class DistanceAnnotation: MeasureAnnotation {
    static let lineWidth: CGFloat = 1.5
    static let leader = 2 * lineWidth

    static var tint: NSColor {
        NSColor(srgbRed: 0.91, green: 0.2, blue: 0.18, alpha: 1)
    }

    override var endPoint: NSPoint {
        didSet { _remeasure() }
    }

    var from: CGPoint {
        CGPoint(x: bounds.minX + startPoint.x, y: bounds.minY + startPoint.y)
    }

    var to: CGPoint {
        CGPoint(x: bounds.minX + endPoint.x, y: bounds.minY + endPoint.y)
    }

    override var anchors: [CGPoint] {
        [from, to]
    }

    convenience init(from: CGPoint, to: CGPoint) {
        let frame = CGRect(corners: from, to)
        self.init(bounds: frame, forType: .line, withProperties: nil)
        color = Self.tint
        let line = PDFBorder()
        line.lineWidth = Self.lineWidth
        border = line
        startLineStyle = .closedArrow
        endLineStyle = .closedArrow
        setValue("/LineDimension", forAnnotationKey: Keys.intent)
        setValue(NSNumber(value: Double(Self.leader)), forAnnotationKey: PDFAnnotationKey(rawValue: "/LL"))
        setValue(NSNumber(value: Double(Self.leader)), forAnnotationKey: PDFAnnotationKey(rawValue: "/LLE"))
        setValue(true, forAnnotationKey: PDFAnnotationKey(rawValue: "/Cap"))
        startPoint = CGPoint(x: from.x - frame.minX, y: from.y - frame.minY)
        endPoint = CGPoint(x: to.x - frame.minX, y: to.y - frame.minY)
    }

    static func preview(from: CGPoint, to: CGPoint, caption: String, rotation: Int, in context: CGContext) {
        Dimension(
            from: from,
            to: to,
            ll: leader,
            lle: leader,
            width: lineWidth,
            caption: MeasureCaption(caption, color: tint),
            rotation: rotation
        )
        .draw(in: context, color: tint)
    }

    override func draw(with box: PDFDisplayBox, in context: CGContext) {
        _dimension.draw(in: context, color: color)
    }

    override fileprivate func _caption(_ format: MeasureFormat) -> String {
        format.length(Self.distance(from, to), units: false)
    }

    override fileprivate func _fit() {
        let (start, end) = (from, to)
        let frame = _dimension.frame
        bounds = frame
        startPoint = CGPoint(x: start.x - frame.minX, y: start.y - frame.minY)
        endPoint = CGPoint(x: end.x - frame.minX, y: end.y - frame.minY)
    }

    private var _dimension: Dimension {
        Dimension(
            from: from,
            to: to,
            ll: _number("/LL"),
            lle: _number("/LLE"),
            width: border?.lineWidth ?? Self.lineWidth,
            caption: MeasureCaption(contents, color: color),
            rotation: page?.rotation ?? 0
        )
    }

    private func _number(_ key: String) -> CGFloat {
        CGFloat((value(forAnnotationKey: PDFAnnotationKey(rawValue: key)) as? NSNumber)?.doubleValue ?? 0)
    }
}

final class PolyMeasureAnnotation: MeasureAnnotation {
    enum Kind {
        case area, perimeter

        var minimum: Int {
            self == .area ? 3 : 2
        }

        var tint: NSColor {
            self == .area ? NSColor(srgbRed: 0.12, green: 0.47, blue: 0.9, alpha: 1) : NSColor(
                srgbRed: 0.6,
                green: 0.3,
                blue: 0.85,
                alpha: 1
            )
        }
    }

    static let lineWidth: CGFloat = 3
    static let fillAlpha: CGFloat = 0.2

    var vertices: [CGPoint] {
        get {
            let numbers = (value(forAnnotationKey: Keys.vertices) as? [Any] ?? []).compactMap { ($0 as? NSNumber)?.doubleValue }
            return stride(from: 0, to: numbers.count - 1, by: 2).map { CGPoint(x: numbers[$0], y: numbers[$0 + 1]) }
        }
        set {
            setValue(newValue.flatMap { [NSNumber(value: Double($0.x)), NSNumber(value: Double($0.y))] }, forAnnotationKey: Keys.vertices)
        }
    }

    var kind: Kind {
        type == "Polygon" ? .area : .perimeter
    }

    override var anchors: [CGPoint] {
        vertices
    }

    override var bounds: NSRect {
        didSet {
            guard !fitting, !vertices.isEmpty, oldValue.width > 0, oldValue.height > 0, oldValue != bounds else { return }
            let (sx, sy) = (bounds.width / oldValue.width, bounds.height / oldValue.height)
            vertices = vertices.map { CGPoint(x: bounds.minX + ($0.x - oldValue.minX) * sx, y: bounds.minY + ($0.y - oldValue.minY) * sy) }
            _remeasure()
        }
    }

    convenience init(kind: Kind, vertices: [CGPoint]) {
        self.init(bounds: .zero, forType: PDFAnnotationSubtype(rawValue: kind == .area ? "/Polygon" : "/PolyLine"), withProperties: nil)
        color = kind.tint
        if kind == .area {
            interiorColor = kind.tint
        }
        let line = PDFBorder()
        line.lineWidth = Self.lineWidth
        border = line
        setValue(kind == .area ? "/PolygonDimension" : "/PolyLineDimension", forAnnotationKey: Keys.intent)
        self.vertices = vertices
    }

    static func area(_ vertices: [CGPoint]) -> Double {
        guard vertices.count > 2 else { return 0 }
        let sum = vertices.indices.reduce(0.0) { sum, i in
            let (a, b) = (vertices[i], vertices[(i + 1) % vertices.count])
            return sum + Double(a.x * b.y - b.x * a.y)
        }
        return abs(sum) * 0.5
    }

    static func perimeter(_ vertices: [CGPoint]) -> Double {
        zip(vertices, vertices.dropFirst()).reduce(0.0) { $0 + Double(distance($1.0, $1.1)) }
    }

    static func preview(_ kind: Kind, vertices: [CGPoint], in context: CGContext) {
        Outline(vertices: vertices, closed: false, width: lineWidth, caption: nil, rotation: 0, crop: nil)
            .draw(in: context, color: kind.tint, fill: kind == .area ? kind.tint.withAlphaComponent(fillAlpha) : nil)
    }

    override func draw(with box: PDFDisplayBox, in context: CGContext) {
        let fill = kind == .area ? (interiorColor ?? color).withAlphaComponent(Self.fillAlpha) : nil
        _outline.draw(in: context, color: color, fill: fill)
    }

    override fileprivate func _caption(_ format: MeasureFormat) -> String {
        kind == .area ? format.area(Self.area(vertices)) : format.length(Self.perimeter(vertices))
    }

    override fileprivate func _fit() {
        bounds = _outline.frame
    }

    private var _outline: Outline {
        Outline(
            vertices: vertices,
            closed: kind == .area,
            width: border?.lineWidth ?? Self.lineWidth,
            caption: MeasureCaption(contents, color: color),
            rotation: page?.rotation ?? 0,
            crop: page?.bounds(for: .cropBox)
        )
    }
}

struct MeasureCaption {
    let line: CTLine
    let width: CGFloat
    let ascent: CGFloat
    let descent: CGFloat

    init?(_ text: String?, color: NSColor) {
        guard let text, !text.isEmpty else { return nil }
        let font = NSFont(name: "Helvetica", size: 12) ?? .systemFont(ofSize: 12)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color.cgColor
        ]
        line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))
        self.ascent = ascent
        self.descent = descent
    }

    var height: CGFloat {
        ascent + descent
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
            context.setFillColor(NSColor.white.withAlphaComponent(0.9).cgColor)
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
    let ll: CGFloat
    let lle: CGFloat
    let width: CGFloat
    let caption: MeasureCaption?
    let rotation: Int

    private var length: CGFloat {
        MeasureAnnotation.distance(from, to)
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

    private var inline: Bool {
        guard let caption else { return true }
        return length - (4 * width + caption.width) > 2 * arrow
    }

    private var side: CGFloat {
        ll < 0 ? -1 : 1
    }

    private var center: CGPoint {
        CGPoint(x: length / 2, y: inline ? ll : ll + side * ((caption?.height ?? 0) / 2 + width + 2))
    }

    private var flip: CGFloat {
        cos(angle - CGFloat(rotation) * .pi / 180) < -0.0001 ? .pi : 0
    }

    private var arrows: [[CGPoint]] {
        let body = inline ? arrow : -arrow
        return [(0, body), (length, -body)].map { tip, body in
            [CGPoint(x: tip, y: ll), CGPoint(x: tip + body, y: ll + 2 * width), CGPoint(x: tip + body, y: ll - 2 * width)]
        }
    }

    private var segments: [(CGFloat, CGFloat)] {
        guard inline, let caption else { return [(0, length)] }
        let gap = caption.width / 2 + width
        return [(0, length / 2 - gap), (length / 2 + gap, length)]
    }

    var frame: CGRect {
        let reach = ll + side * lle
        let local = arrows.flatMap(\.self) + [
            CGPoint(x: 0, y: 0),
            CGPoint(x: length, y: 0),
            CGPoint(x: 0, y: reach),
            CGPoint(x: length, y: reach)
        ]
        var rect = _enclosing(local.map { $0.applying(place) })
        if let caption {
            rect = rect.union(caption.frame(at: center.applying(place), angle: angle + flip, pill: false))
        }
        return rect.insetBy(dx: -width, dy: -width)
    }

    func draw(in context: CGContext, color: NSColor) {
        context.saveGState()
        context.concatenate(place)
        context.setStrokeColor(color.cgColor)
        context.setFillColor(color.cgColor)
        context.setLineWidth(width)
        if ll != 0 || lle != 0 {
            for x in [0, length] {
                context.move(to: CGPoint(x: x, y: 0))
                context.addLine(to: CGPoint(x: x, y: ll + side * lle))
            }
        }
        for (start, end) in segments where end > start {
            context.move(to: CGPoint(x: start, y: ll))
            context.addLine(to: CGPoint(x: end, y: ll))
        }
        context.strokePath()
        for triangle in arrows {
            context.addLines(between: triangle)
            context.closePath()
        }
        context.fillPath()
        caption?.draw(at: center, angle: flip, pill: false, in: context)
        context.restoreGState()
    }
}

private struct Outline {
    let vertices: [CGPoint]
    let closed: Bool
    let width: CGFloat
    let caption: MeasureCaption?
    let rotation: Int
    let crop: CGRect?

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
        var rect = _enclosing(vertices).insetBy(dx: -(width / 2 + 1), dy: -(width / 2 + 1))
        if let caption, let center {
            rect = rect.union(caption.frame(at: center, angle: angle, pill: true))
        }
        return rect
    }

    func draw(in context: CGContext, color: NSColor, fill: NSColor?) {
        guard vertices.count > 1 else { return }
        let path = CGMutablePath()
        path.addLines(between: vertices)
        if closed {
            path.closeSubpath()
        }
        context.saveGState()
        context.setLineWidth(width)
        context.setLineJoin(.round)
        context.setLineCap(.round)
        if let fill {
            context.addPath(path)
            context.setFillColor(fill.cgColor)
            context.fillPath()
        }
        context.addPath(path)
        context.setStrokeColor(color.cgColor)
        context.strokePath()
        context.restoreGState()
        if let caption, let center {
            caption.draw(at: center, angle: angle, pill: true, in: context)
        }
    }
}

private func _enclosing(_ points: [CGPoint]) -> CGRect {
    let xs = points.map(\.x), ys = points.map(\.y)
    guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return .zero }
    return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
}
