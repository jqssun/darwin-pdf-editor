import AppKit
import CoreText
import PDFKit

extension PDFAnnotationSubtype {
    static let squiggly = PDFAnnotationSubtype(rawValue: "/Squiggly")
    static let polygon = PDFAnnotationSubtype(rawValue: "/Polygon")
    static let polyLine = PDFAnnotationSubtype(rawValue: "/PolyLine")
}

extension PDFAnnotationKey {
    // alpha gets baked into /AP
    static let opacity = PDFAnnotationKey(rawValue: "/PDFEditorOpacity")
    static let creationDate = PDFAnnotationKey(rawValue: "/CreationDate")
    static let defaultStyle = PDFAnnotationKey(rawValue: "/DS")
    static let rotation = PDFAnnotationKey(rawValue: "/Rotate")
    static let borderEffect = PDFAnnotationKey(rawValue: "/BE")
    static let rectDifferences = PDFAnnotationKey(rawValue: "/RD")
}

extension PDFAnnotation {
    var opacity: CGFloat {
        get { (value(forAnnotationKey: .opacity) as? NSNumber).map { CGFloat($0.doubleValue) } ?? 1 }
        set {
            if newValue < 1 {
                setValue(NSNumber(value: Double(newValue)), forAnnotationKey: .opacity)
            } else {
                removeValue(forAnnotationKey: .opacity)
            }
        }
    }

    var stroke: RGBA? {
        get { (value(forAnnotationKey: .color) as? NSColor).map(RGBA.init).flatMap { $0.visible ? $0 : nil } }
        set {
            if let newValue, newValue.visible {
                color = newValue.ns
            } else {
                removeValue(forAnnotationKey: .color)
            }
        }
    }

    var fill: RGBA? {
        get { (value(forAnnotationKey: .interiorColor) as? NSColor).map(RGBA.init).flatMap { $0.visible ? $0 : nil } }
        set {
            if let newValue, newValue.visible {
                setValue(newValue.ns, forAnnotationKey: .interiorColor)
            } else {
                removeValue(forAnnotationKey: .interiorColor)
            }
        }
    }

    var dash: [CGFloat] {
        border?.dashPattern?.compactMap { ($0 as? NSNumber).map { CGFloat($0.doubleValue) } } ?? []
    }

    var cloud: Double? {
        get {
            guard let effect = value(forAnnotationKey: .borderEffect) as? [String: Any], effect["/S"] as? String == "/C" else { return nil }
            return (effect["/I"] as? NSNumber)?.doubleValue ?? 0
        }
        set {
            if let newValue {
                setValue(["/S": "/C", "/I": NSNumber(value: newValue)], forAnnotationKey: .borderEffect)
            } else {
                removeValue(forAnnotationKey: .borderEffect)
            }
        }
    }

    var margin: CGFloat {
        get { (value(forAnnotationKey: .rectDifferences) as? [NSNumber])?.first.map { CGFloat($0.doubleValue) } ?? 0 }
        set {
            if newValue > 0 {
                setValue(Array(repeating: NSNumber(value: Double(newValue)), count: 4), forAnnotationKey: .rectDifferences)
            } else {
                removeValue(forAnnotationKey: .rectDifferences)
            }
        }
    }

    var multiplies: Bool {
        type == "Highlight"
    }

    var creationDate: Date? {
        (value(forAnnotationKey: .creationDate) as? String).flatMap(PDFDate.date)
    }

    var rotation: Int {
        // counterclockwise, snapped to quarter turns
        get { Self._quarter((value(forAnnotationKey: .rotation) as? NSNumber)?.doubleValue ?? 0) }
        set {
            let turn = Self._quarter(Double(newValue))
            if turn == 0 {
                removeValue(forAnnotationKey: .rotation)
            } else {
                setValue(NSNumber(value: turn), forAnnotationKey: .rotation)
            }
        }
    }

    private static func _quarter(_ degrees: Double) -> Int {
        (Int((degrees / 90).rounded()) * 90 % 360 + 360) % 360
    }
}

extension CGRect {
    func turned(_ degrees: Int) -> CGRect {
        degrees % 180 == 0 ? self : CGRect(x: midX - height / 2, y: midY - width / 2, width: height, height: width)
    }
}

enum PDFDate {
    static func string(from date: Date) -> String {
        "D:" + _formatter.string(from: date) + "Z00'00'"
    }

    static func date(from text: String) -> Date? {
        let digits = text.drop { !$0.isNumber }.prefix(14)
        return digits.count == 14 ? _formatter.date(from: String(digits)) : nil
    }

    private static let _formatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMddHHmmss"
        return formatter
    }()
}

final class StyledAnnotation: PDFAnnotation {
    var art: Art?

    convenience init(_ subtype: PDFAnnotationSubtype, bounds: CGRect, author: String) {
        self.init(bounds: bounds, forType: subtype, withProperties: nil)
        setValue(UUID().uuidString, forAnnotationKey: .name)
        setValue(PDFDate.string(from: Date()), forAnnotationKey: .creationDate)
        userName = author
    }

    override func draw(with box: PDFDisplayBox, in context: CGContext) {
        let stamp = type == "Stamp" ? StampStyle(self) : nil
        guard art != nil || stamp != nil || _custom else {
            super.draw(with: box, in: context)
            return
        }
        context.saveGState()
        defer { context.restoreGState() }
        // pdfkit drops transparency groups from saved /AP of opened files, so alpha goes per drawing op
        context.setAlpha(opacity)
        let rect = _upright(context)
        if let art {
            art.draw(in: rect, context: context)
        } else if let stamp {
            stamp.draw(in: rect, context: context, date: creationDate ?? modificationDate ?? Date())
        } else {
            _drawContent(context, in: rect)
        }
    }

    private var _custom: Bool {
        switch type {
        case "Squiggly": true
        case "FreeText": fill != nil || value(forAnnotationKey: .defaultStyle) != nil || value(forAnnotationKey: .richText) != nil
            || rotation != 0
        case "Square", "Circle": opacity < 1 || stroke == nil || cloud != nil || hatch != nil
        case "Polygon", "PolyLine": !MeasureAnnotation.isMeasurement(self)
        case "Ink": opacity < 1 || stroke == nil || value(forAnnotationKey: .widths) != nil
        case "Line": opacity < 1 || stroke == nil
        default: false
        }
    }

    private func _upright(_ context: CGContext) -> CGRect {
        let turn = rotation
        guard turn != 0 else { return bounds }
        context.translateBy(x: bounds.midX, y: bounds.midY)
        context.rotate(by: CGFloat(turn) * .pi / 180)
        context.translateBy(x: -bounds.midX, y: -bounds.midY)
        return bounds.turned(turn)
    }

    private func _drawContent(_ context: CGContext, in rect: CGRect) {
        let width = border?.lineWidth ?? 1
        let color = stroke?.ns ?? .clear
        context.setStrokeColor(color.cgColor)
        context.setLineWidth(width)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        switch type {
        case "Squiggly":
            Self.squiggle(quadRects, color: color, in: context)
        case "FreeText":
            if let fill { context.setFillColor(fill.ns.cgColor); context.fill(rect) }
            FreeTextLayout.draw(richText, in: rect.insetBy(dx: FreeTextLayout.inset, dy: FreeTextLayout.inset), context: context)
        case "Square", "Circle", "Polygon", "PolyLine":
            let open = type == "PolyLine"
            let path = open || type == "Polygon"
                ? Cloud.polygon(vertices, closed: !open, width: width, intensity: cloud)
                : Cloud.outline(bounds.insetBy(dx: margin, dy: margin), ellipse: type == "Circle", width: width, intensity: cloud)
            context.setLineDash(phase: 0, lengths: dash)
            context.paint(path, fill: open ? nil : fill?.ns, hatch: open ? nil : hatch, stroke: stroke?.ns)
        case "Line":
            let origin = bounds.origin
            let start = CGPoint(x: origin.x + startPoint.x, y: origin.y + startPoint.y)
            let end = CGPoint(x: origin.x + endPoint.x, y: origin.y + endPoint.y)
            context.setLineDash(phase: 0, lengths: dash)
            context.strokeLineSegments(between: [start, end])
            context.setLineDash(phase: 0, lengths: [])
            Self.arrowhead(endLineStyle, at: end, from: start, width: width, color: color, in: context)
            Self.arrowhead(startLineStyle, at: start, from: end, width: width, color: color, in: context)
        case "Ink":
            InkSignature.stroke(ink, color: color, in: context)
        default:
            break
        }
    }

    static func squiggle(_ rects: [CGRect], color: NSColor, in context: CGContext) {
        context.setStrokeColor(color.cgColor)
        for rect in rects {
            let amplitude = max(rect.height * 0.06, 0.6)
            let points = stride(from: rect.minX, through: rect.maxX, by: amplitude * 2).enumerated().map { index, x in
                CGPoint(x: x, y: rect.minY + amplitude * (index.isMultiple(of: 2) ? 0.5 : 2.5))
            }
            context.setLineWidth(max(rect.height / 16, 0.5))
            context.addLines(between: points)
            context.strokePath()
        }
    }

    static func arrowhead(
        _ style: PDFLineStyle,
        at tip: CGPoint,
        from tail: CGPoint,
        width: CGFloat,
        color: NSColor,
        in context: CGContext
    ) {
        guard style == .openArrow || style == .closedArrow else { return }
        let angle = atan2(tip.y - tail.y, tip.x - tail.x)
        let length = max(width * 3, 6)
        let spread = CGFloat.pi / 6
        let left = CGPoint(x: tip.x - length * cos(angle - spread), y: tip.y - length * sin(angle - spread))
        let right = CGPoint(x: tip.x - length * cos(angle + spread), y: tip.y - length * sin(angle + spread))
        context.addLines(between: [left, tip, right])
        if style == .closedArrow {
            context.closePath()
            context.setFillColor(color.cgColor)
            context.drawPath(using: .fillStroke)
        } else {
            context.strokePath()
        }
    }
}

final class AnnotationClasses: NSObject, PDFDocumentDelegate, @unchecked Sendable {
    static let shared = AnnotationClasses()
    private static let styled: Set = ["Squiggly", "Stamp", "FreeText", "Square", "Circle", "Polygon", "PolyLine", "Line", "Ink"]

    func `class`(forAnnotationType annotationType: String) -> AnyClass {
        if annotationType == "Widget" { return FormWidget.self }
        return Self.styled.contains(annotationType) ? StyledAnnotation.self : PDFAnnotation.self
    }
}

enum FreeTextLayout {
    static let inset: CGFloat = 2

    static func size(of text: NSAttributedString, maxWidth: CGFloat) -> CGSize {
        let size = CTFramesetterSuggestFrameSizeWithConstraints(
            CTFramesetterCreateWithAttributedString(text),
            CFRange(),
            nil,
            CGSize(width: maxWidth, height: .greatestFiniteMagnitude),
            nil
        )
        return CGSize(width: ceil(size.width), height: ceil(size.height))
    }

    static func draw(_ text: NSAttributedString, in rect: CGRect, context: CGContext) {
        let setter = CTFramesetterCreateWithAttributedString(text)
        let frame = CTFramesetterCreateFrame(setter, CFRange(), CGPath(rect: rect, transform: nil), nil)
        context.saveGState()
        context.textMatrix = .identity
        CTFrameDraw(frame, context)
        context.restoreGState()
    }

    static func fit(_ text: NSAttributedString, typing: TextAttributes, topLeft: CGPoint, maxWidth: CGFloat) -> CGRect {
        let sample = text.length > 0 ? text : NSAttributedString(string: " ", attributes: typing)
        let font = sample.attribute(.font, at: 0, effectiveRange: nil) as? NSFont ?? .systemFont(ofSize: 12)
        let pad = inset * 2
        let fitted = size(of: sample, maxWidth: max(maxWidth - pad, font.pointSize))
        let width = max(fitted.width, font.pointSize) + pad
        let height = fitted.height + pad
        return CGRect(x: topLeft.x, y: topLeft.y - height, width: width, height: height)
    }

    static func style(font: NSFont, color: RGBA) -> String {
        "font-family: \(font.fontName); font-size: \(Int(font.pointSize))pt; color: \(color.hex)"
    }

    static func line(_ text: String, font: NSFont, color: NSColor) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            .font: font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color.cgColor
        ]))
    }
}
