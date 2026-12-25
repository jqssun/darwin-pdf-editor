import Foundation

extension ToolKind {
    @MainActor
    init?(_ annot: Annot) {
        switch annot.subtype {
        case "Highlight": self = .highlight
        case "Underline": self = .underline
        case "Squiggly": self = .squiggly
        case "StrikeOut": self = .strikethrough
        case "Ink": self = .pen
        case "FreeText": self = annot.intent == ToolKind.typewriter.intent ? .typewriter : .text
        case "Square": self = .rect
        case "Circle": self = .ellipse
        case "Polygon" where !MeasureArt.isMeasurement(annot): self = .polygon
        case "PolyLine" where !MeasureArt.isMeasurement(annot): self = .polyline
        case "Line": self = annot.endings == ("None", "None") ? .line : .arrow
        case "Text": self = .note
        case "Stamp" where annot.akKind?.isShape == true: self = .akShape
        default: return nil
        }
    }
}

extension ToolParams {
    @MainActor
    init(_ annot: Annot, kind: ToolKind, base: ToolParams) {
        self = base
        let level = kind.hasOpacity ? annot.stroke?.a ?? annot.fill?.a ?? 1 : 1
        opacity = level > 0 ? level : 1
        let scaled = { (color: RGBA) in kind.hasOpacity ? color.with(alpha: min(1, color.a / opacity)) : color }
        if kind.isFreeText {
            let text = annot.attributedText
            self = ToolParams(text.length > 0 ? text.attributes(at: 0, effectiveRange: nil) : annot.textAttributes, base: base)
            opacity = 1
        } else {
            color = annot.stroke.map(scaled) ?? .clear
        }
        fill = annot.fill.map(scaled) ?? .clear
        width = annot.hasBorder ? Double(annot.borderWidth) : base.width
        border = kind.hasCloud && annot.cloud != nil ? .cloud
            : kind == .akShape ? annot.akModel?.flag("dashed") == true ? .akDashed : .solid : BorderStyle(dash: annot.dash)
        hatch = annot.hatch
        blend = annot.blend
        if kind.hasIcon {
            icon = annot.icon ?? NoteIcon.note.rawValue
        }
    }

    @MainActor
    func apply(to annot: Annot, kind: ToolKind) {
        annot.blend = blend
        if kind.isFreeText {
            let old = ToolParams(annot, kind: kind, base: self)
            let text = NSMutableAttributedString(attributedString: annot.attributedText)
            text.restyle(NSRange(location: 0, length: text.length)) { restyle($0, from: old) }
            let upright = annot.inner.turned(annot.rotation)
            let crop = annot.page?.cropBox
            let fitted = FreeTextLayout.fit(
                text,
                typing: restyle(annot.textAttributes, from: old),
                topLeft: CGPoint(x: upright.minX, y: upright.maxY),
                maxWidth: (crop?.maxX ?? upright.maxX) - upright.minX
            ).turned(annot.rotation)
            annot.attributedText = text
            annot.inner = crop.map { fitted.clamped(in: $0) } ?? fitted
            annot.stroke = color
            annot.fill = fill
            return
        }
        annot.stroke = faded(color, kind: kind)
        if kind.hasFill {
            annot.fill = faded(fill, kind: kind)
        }
        if kind.hasWidth || kind.hasBorder {
            annot.setBorder(width: width, dash: kind == .akShape ? [] : kind.hasBorder ? border.dash : annot.dash)
        }
        if kind == .akShape, var model = annot.akModel {
            model["dashed"] = .bool(border == .akDashed)
            AKExtras.place(model, on: annot)
        }
        if kind.hasCloud {
            annot.clouded(cloud.map { annot.cloud ?? $0 })
        }
        if kind.hasHatch {
            annot.hatch = hatch
        }
        if kind.hasIcon {
            annot.icon = icon
        }
        annot.refit(kind, width: width)
        if MeasureArt.isMeasurement(annot) {
            MeasureArt.remeasure(annot)
        }
    }
}

extension Annot {
    func clouded(_ intensity: Double?) {
        cloud = intensity
        if subtype == "Polygon" { intent = intensity == nil ? nil : "PolygonCloud" }
    }

    @MainActor
    func refit(_ kind: ToolKind, width: CGFloat) {
        if kind.isVertex {
            rect = Cloud.frame(points, width: width, intensity: kind.hasCloud ? cloud : nil)
        } else if kind.hasCloud {
            let inner = rect.insetBy(dx: margin, dy: margin)
            let next = Cloud.margin(width: width, intensity: cloud, ellipse: kind == .ellipse)
            margin = next
            rect = inner.insetBy(dx: -next, dy: -next)
        }
    }
}

@MainActor
enum Properties {
    static func change(
        _ annot: Annot,
        editor: DocumentEditor,
        name: String = String(localized: "Change Properties"),
        _ edit: (Annot) -> Void
    ) {
        guard annot.page != nil else { return }
        let before = annot.dict
        editor.begin()
        edit(annot)
        if annot.dict == before {
            editor.cancel()
        } else {
            editor.commit(name)
        }
    }
}
