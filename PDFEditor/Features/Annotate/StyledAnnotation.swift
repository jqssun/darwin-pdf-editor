import AppKit
import CoreText
import PDFKit

extension PDFAnnotationSubtype {
    static let squiggly = PDFAnnotationSubtype(rawValue: "/Squiggly")
}

extension PDFAnnotationKey {
    // alpha gets baked into /AP
    static let opacity = PDFAnnotationKey(rawValue: "/PDFEditorOpacity")
    static let creationDate = PDFAnnotationKey(rawValue: "/CreationDate")
    static let defaultStyle = PDFAnnotationKey(rawValue: "/DS")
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

    var textStyle: (font: NSFont, color: NSColor) {
        let parsed = (value(forAnnotationKey: .defaultStyle) as? String).map(FreeTextLayout.parse)
        return (parsed?.font ?? font ?? .systemFont(ofSize: 12), parsed?.color ?? fontColor ?? .black)
    }

    var creationDate: Date? {
        (value(forAnnotationKey: .creationDate) as? String).flatMap(PDFDate.date)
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
    convenience init(_ subtype: PDFAnnotationSubtype, bounds: CGRect, author: String) {
        self.init(bounds: bounds, forType: subtype, withProperties: nil)
        setValue(UUID().uuidString, forAnnotationKey: .name)
        setValue(PDFDate.string(from: Date()), forAnnotationKey: .creationDate)
        userName = author
    }

    override func draw(with box: PDFDisplayBox, in context: CGContext) {
        let stamp = type == "Stamp" ? StampStyle(self) : nil
        guard stamp != nil || _custom else {
            super.draw(with: box, in: context)
            return
        }
        context.saveGState()
        defer { context.restoreGState() }
        let alpha = opacity
        if alpha < 1 {
            context.setAlpha(alpha)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
        }
        if let stamp {
            stamp.draw(in: bounds, context: context, date: creationDate ?? modificationDate ?? Date())
        } else {
            _drawContent(context)
        }
        if alpha < 1 {
            context.endTransparencyLayer()
        }
    }

    private var _custom: Bool {
        switch type {
        case "Squiggly": true
        case "FreeText": fill != nil || value(forAnnotationKey: .defaultStyle) != nil
        case "Square", "Circle", "Line", "Ink": opacity < 1 || stroke == nil
        default: false
        }
    }

    private func _drawContent(_ context: CGContext) {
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
            if let fill { context.setFillColor(fill.ns.cgColor); context.fill(bounds) }
            let style = textStyle
            FreeTextLayout.draw(
                contents ?? "",
                font: style.font,
                color: style.color,
                alignment: alignment,
                in: bounds.insetBy(dx: FreeTextLayout.inset, dy: FreeTextLayout.inset),
                context: context
            )
        case "Square", "Circle":
            let rect = bounds.insetBy(dx: width / 2, dy: width / 2)
            let path = type == "Square" ? CGPath(rect: rect, transform: nil) : CGPath(ellipseIn: rect, transform: nil)
            if let fill { context.setFillColor(fill.ns.cgColor); context.addPath(path); context.fillPath() }
            if stroke != nil {
                context.setLineDash(phase: 0, lengths: dash)
                context.addPath(path)
                context.strokePath()
            }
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
            for stroke in strokes where !stroke.isEmpty {
                context.addLines(between: stroke.count == 1 ? [stroke[0], stroke[0]] : stroke)
            }
            context.strokePath()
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
    private static let styled: Set = ["Squiggly", "Stamp", "FreeText", "Square", "Circle", "Line", "Ink"]

    func `class`(forAnnotationType annotationType: String) -> AnyClass {
        Self.styled.contains(annotationType) ? StyledAnnotation.self : PDFAnnotation.self
    }
}

enum FreeTextLayout {
    static let inset: CGFloat = 2

    static func size(of text: String, font: NSFont, maxWidth: CGFloat) -> CGSize {
        let setter = CTFramesetterCreateWithAttributedString(_string(
            text.isEmpty ? " " : text,
            font: font,
            color: .black,
            alignment: .natural
        ))
        let size = CTFramesetterSuggestFrameSizeWithConstraints(
            setter,
            CFRange(),
            nil,
            CGSize(width: maxWidth, height: .greatestFiniteMagnitude),
            nil
        )
        return CGSize(width: ceil(size.width), height: ceil(size.height))
    }

    static func draw(_ text: String, font: NSFont, color: NSColor, alignment: NSTextAlignment, in rect: CGRect, context: CGContext) {
        let setter = CTFramesetterCreateWithAttributedString(_string(text, font: font, color: color, alignment: alignment))
        let frame = CTFramesetterCreateFrame(setter, CFRange(), CGPath(rect: rect, transform: nil), nil)
        context.saveGState()
        context.textMatrix = .identity
        CTFrameDraw(frame, context)
        context.restoreGState()
    }

    static func fit(_ text: String, font: NSFont, topLeft: CGPoint, maxWidth: CGFloat) -> CGRect {
        let pad = inset * 2
        let fitted = size(of: text, font: font, maxWidth: max(maxWidth - pad, font.pointSize))
        let width = max(fitted.width, font.pointSize) + pad
        let height = fitted.height + pad
        return CGRect(x: topLeft.x, y: topLeft.y - height, width: width, height: height)
    }

    static func style(font: NSFont, color: RGBA) -> String {
        let hex = String(format: "#%02X%02X%02X", Int(color.r * 255), Int(color.g * 255), Int(color.b * 255))
        return "font-family: \(font.fontName); font-size: \(Int(font.pointSize))pt; color: \(hex)"
    }

    static func parse(_ style: String) -> (font: NSFont?, color: NSColor?) {
        var fields: [String: String] = [:]
        for part in style.split(separator: ";") {
            let pair = part.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if pair.count == 2 { fields[pair[0].lowercased()] = pair[1] }
        }
        let size = fields["font-size"].flatMap { Double($0.replacingOccurrences(of: "pt", with: "")) } ?? 12
        let hex = fields["color"].flatMap { $0.hasPrefix("#") ? UInt32($0.dropFirst(), radix: 16) : nil }
        return (
            fields["font-family"].flatMap { NSFont(name: $0, size: size) },
            hex.map { RGBA(Double($0 >> 16 & 0xFF), Double($0 >> 8 & 0xFF), Double($0 & 0xFF)).ns }
        )
    }

    static func line(_ text: String, font: NSFont, color: NSColor) -> CTLine {
        CTLineCreateWithAttributedString(_string(text, font: font, color: color, alignment: .natural))
    }

    private static func _string(_ text: String, font: NSFont, color: NSColor, alignment: NSTextAlignment) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        return NSAttributedString(string: text, attributes: [
            .font: font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color.cgColor,
            .paragraphStyle: paragraph
        ])
    }
}
