import AppKit
import PDFKit

struct AnnotationStyle: Equatable {
    var bounds: CGRect
    var color: RGBA?
    var fill: RGBA?
    var text: NSAttributedString?
    var contents: String?
    var width: CGFloat?
    var dash: [CGFloat]
    var opacity: CGFloat
    var start: PDFLineStyle
    var end: PDFLineStyle
    var cloud: Double?
    var margin: CGFloat
    var hatch: Hatch?

    init(_ annotation: PDFAnnotation) {
        bounds = annotation.bounds
        color = annotation.stroke
        fill = annotation.fill
        if annotation.type == "FreeText" {
            text = annotation.richText
        }
        contents = annotation.contents
        width = annotation.border?.lineWidth
        dash = annotation.dash
        opacity = annotation.opacity
        start = annotation.startLineStyle
        end = annotation.endLineStyle
        cloud = annotation.cloud
        margin = annotation.margin
        hatch = annotation.hatch
    }

    func restore(_ annotation: PDFAnnotation) {
        let now = AnnotationStyle(annotation)
        if now.bounds != bounds { annotation.bounds = bounds }
        if now.color != color { annotation.stroke = color }
        if now.fill != fill { annotation.fill = fill }
        if now.text != text, let text { annotation.richText = text }
        if now.contents != contents { annotation.contents = contents }
        if now.width != width || now.dash != dash, let width { annotation.border = PDFBorder(width: width, dash: dash) }
        if now.opacity != opacity { annotation.opacity = opacity }
        if now.start != start { annotation.startLineStyle = start }
        if now.end != end { annotation.endLineStyle = end }
        if now.cloud != cloud { annotation.cloud = cloud }
        if now.margin != margin { annotation.margin = margin }
        if now.hatch != hatch { annotation.hatch = hatch }
    }
}

extension ToolKind {
    init?(_ annotation: PDFAnnotation) {
        switch annotation.type {
        case "Highlight": self = .highlight
        case "Underline": self = .underline
        case "Squiggly": self = .squiggly
        case "StrikeOut": self = .strikethrough
        case "Ink": self = .pen
        case "FreeText": self = .text
        case "Square": self = .rect
        case "Circle": self = .ellipse
        case "Polygon" where !MeasureAnnotation.isMeasurement(annotation): self = .polygon
        case "PolyLine" where !MeasureAnnotation.isMeasurement(annotation): self = .polyline
        case "Line": self = annotation.startLineStyle == .none && annotation.endLineStyle == .none ? .line : .arrow
        case "Text": self = .note
        default: return nil
        }
    }
}

extension ToolParams {
    init(_ annotation: PDFAnnotation, kind: ToolKind, base: ToolParams) {
        self = base
        if kind == .text {
            let text = annotation.richText
            self = ToolParams(text.length > 0 ? text.attributes(at: 0, effectiveRange: nil) : annotation.textAttributes, base: base)
        } else {
            color = annotation.stroke ?? .clear
        }
        fill = annotation.fill ?? .clear
        width = annotation.border.map { Double($0.lineWidth) } ?? base.width
        opacity = annotation.opacity
        border = annotation.cloud == nil ? BorderStyle(dash: annotation.dash) : .cloud
        hatch = annotation.hatch
    }

    func apply(to annotation: PDFAnnotation, kind: ToolKind) {
        var style = AnnotationStyle(annotation)
        if kind == .text, let current = style.text {
            let old = ToolParams(annotation, kind: kind, base: self)
            let text = NSMutableAttributedString(attributedString: current)
            text.restyle(NSRange(location: 0, length: text.length)) { restyle($0, from: old) }
            style.text = text
            style.color = color
            style.fill = fill.visible ? fill : nil
            let upright = style.bounds.turned(annotation.rotation)
            style.bounds = FreeTextLayout.fit(
                text,
                typing: restyle(annotation.textAttributes, from: old),
                topLeft: CGPoint(x: upright.minX, y: upright.maxY),
                maxWidth: (annotation.page?.bounds(for: .cropBox).maxX ?? upright.maxX) - upright.minX
            ).turned(annotation.rotation)
        } else {
            style.color = color
        }
        if kind.fillPalette != nil, kind != .text {
            style.fill = fill.visible ? fill : nil
        }
        if kind.hasWidth {
            style.width = width
        }
        if kind.hasBorder {
            style.dash = border.dash
            style.width = width
        }
        if kind.hasCloud {
            style.cloud = cloud.map { style.cloud ?? $0 }
        }
        if kind.hasHatch {
            style.hatch = hatch
        }
        if kind.isVertex {
            style.bounds = Cloud.frame(annotation.vertices, width: width, intensity: style.cloud)
        } else if kind.hasCloud {
            let inner = style.bounds.insetBy(dx: style.margin, dy: style.margin)
            style.margin = Cloud.margin(width: width, intensity: style.cloud, ellipse: kind == .ellipse)
            style.bounds = inner.insetBy(dx: -style.margin, dy: -style.margin)
        }
        if kind.hasOpacity {
            style.opacity = opacity
        }
        style.restore(annotation)
    }
}

@MainActor
enum Properties {
    static func change(
        _ annotation: PDFAnnotation,
        editor: DocumentEditor,
        name: String = String(localized: "Change Properties"),
        _ edit: (PDFAnnotation) -> Void
    ) {
        guard let page = annotation.page else { return }
        let before = AnnotationStyle(annotation)
        edit(annotation)
        let after = AnnotationStyle(annotation)
        guard before != after else { return }
        editor.perform(
            name,
            on: editor.document.index(for: page),
            change: { _ in after.restore(annotation) },
            revert: { _ in before.restore(annotation) }
        )
    }
}
