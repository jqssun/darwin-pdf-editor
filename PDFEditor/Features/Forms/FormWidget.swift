import AppKit
import PDFKit

/// saves this drawing as /AP
final class FormWidget: PDFAnnotation {
    struct Shown: Equatable {
        let value: String
        let text: String
    }

    private static let highlight = CGColor(red: 0.6, green: 0.757, blue: 0.855, alpha: 1)

    var shown: Shown?

    override func draw(with box: PDFDisplayBox, in context: CGContext) {
        if fieldKind == .list, isMultiSelect, let selected = selectedIndices.map(Set.init) {
            return _drawList(selected, in: context)
        }
        guard let shown, let raw = widgetStringValue, raw == shown.value else { return super.draw(with: box, in: context) }
        widgetStringValue = shown.text
        super.draw(with: box, in: context)
        widgetStringValue = raw
    }

    private func _drawList(_ selected: Set<Int>, in context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        if let fill = backgroundColor {
            context.setFillColor(fill.cgColor)
            context.fill(bounds)
        }
        let width = border?.lineWidth ?? 1
        if let stroke = (value(forAnnotationKey: .widgetAppearanceDictionary) as? PDFAppearanceCharacteristics)?.borderColor, width > 0 {
            context.setStrokeColor(stroke.cgColor)
            context.setLineWidth(width)
            context.stroke(bounds.insetBy(dx: width / 2, dy: width / 2))
        }
        let inner = bounds.insetBy(dx: width + 1, dy: width + 1)
        context.clip(to: inner)
        let font = fieldFont
        let line = ceil(font.ascender - font.descender)
        let top = (value(forAnnotationKey: .topIndex) as? NSNumber)?.intValue ?? 0
        for (row, option) in (choices ?? []).enumerated().dropFirst(top) {
            let y = inner.maxY - CGFloat(row - top + 1) * line
            guard y + line > inner.minY else { break }
            if selected.contains(row) {
                context.setFillColor(Self.highlight)
                context.fill(CGRect(x: inner.minX, y: y, width: inner.width, height: line))
            }
            context.textMatrix = .identity
            context.textPosition = CGPoint(x: inner.minX + 1, y: y - font.descender)
            CTLineDraw(FreeTextLayout.line(option, font: font, color: fontColor ?? .black), context)
        }
    }
}
