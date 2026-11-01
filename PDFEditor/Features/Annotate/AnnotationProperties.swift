import AppKit
import PDFKit

struct AnnotationStyle: Equatable {
    var bounds: CGRect
    var color: RGBA?
    var fill: RGBA?
    var fontColor: RGBA?
    var font: NSFont?
    var contents: String?
    var width: CGFloat?
    var dash: [CGFloat]
    var opacity: CGFloat
    var start: PDFLineStyle
    var end: PDFLineStyle

    init(_ annotation: PDFAnnotation) {
        bounds = annotation.bounds
        color = annotation.stroke
        fill = annotation.fill
        if annotation.type == "FreeText" {
            let style = annotation.textStyle
            font = style.font
            fontColor = RGBA(style.color)
        }
        contents = annotation.contents
        width = annotation.border?.lineWidth
        dash = annotation.dash
        opacity = annotation.opacity
        start = annotation.startLineStyle
        end = annotation.endLineStyle
    }

    func restore(_ annotation: PDFAnnotation) {
        let now = AnnotationStyle(annotation)
        if now.bounds != bounds { annotation.bounds = bounds }
        if now.color != color { annotation.stroke = color }
        if now.fill != fill { annotation.fill = fill }
        if now.fontColor != fontColor || now.font != font, let font, let fontColor {
            annotation.font = font
            annotation.fontColor = fontColor.ns
            annotation.setValue(FreeTextLayout.style(font: font, color: fontColor), forAnnotationKey: .defaultStyle)
        }
        if now.contents != contents { annotation.contents = contents }
        if now.width != width || now.dash != dash, let width { annotation.border = PDFBorder(width: width, dash: dash) }
        if now.opacity != opacity { annotation.opacity = opacity }
        if now.start != start { annotation.startLineStyle = start }
        if now.end != end { annotation.endLineStyle = end }
    }
}

extension ToolKind {
    init?(_ annotation: PDFAnnotation) {
        switch annotation.type {
        case "Highlight": self = .highlight
        case "Underline": self = .underline
        case "Squiggly": self = .squiggly
        case "StrikeOut": self = .strikeout
        case "Ink": self = .pen
        case "FreeText": self = .text
        case "Square": self = .rect
        case "Circle": self = .ellipse
        case "Line": self = annotation.startLineStyle == .none && annotation.endLineStyle == .none ? .line : .arrow
        case "Text": self = .note
        default: return nil
        }
    }
}

extension ToolParams {
    init(_ annotation: PDFAnnotation, kind: ToolKind, base: ToolParams) {
        self = base
        let text = annotation.textStyle
        color = kind == .text ? RGBA(text.color) : annotation.stroke ?? .clear
        fill = annotation.fill ?? .clear
        width = annotation.border.map { Double($0.lineWidth) } ?? base.width
        opacity = annotation.opacity
        border = BorderStyle(dash: annotation.dash)
        if kind == .text {
            font = text.font.fontName
            fontSize = text.font.pointSize
        }
    }

    func apply(to annotation: PDFAnnotation, kind: ToolKind) {
        var style = AnnotationStyle(annotation)
        if kind == .text {
            style.fontColor = color
            style.color = color
            style.font = nsFont
            style.fill = fill.visible ? fill : nil
            if let contents = annotation.contents {
                style.bounds = FreeTextLayout.fit(
                    contents,
                    font: nsFont,
                    topLeft: CGPoint(x: style.bounds.minX, y: style.bounds.maxY),
                    maxWidth: (annotation.page?.bounds(for: .cropBox).maxX ?? style.bounds.maxX) - style.bounds.minX
                )
            }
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
