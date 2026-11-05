#if os(macOS)
import AppKit
#else
import UIKit
#endif

@MainActor
enum AKShapeText {
    struct Layout {
        let text: NSAttributedString
        let bounds: CGRect
        let container: CGSize
        let exclusion: PlatformBezierPath?
        let clip: CGRect
        let clipped: Bool

        @MainActor
        func draw(in context: CGContext) {
            AKShapeText._typeset(text, container: container, exclusion: exclusion) { manager, range in
                context.saveGState()
                context.clip(to: clip)
                context.translateBy(x: 0, y: 2 * bounds.minY + container.height)
                context.scaleBy(x: 1, y: -1)
                #if os(macOS)
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
                manager.drawGlyphs(forGlyphRange: range, at: bounds.origin)
                NSGraphicsContext.restoreGraphicsState()
                #else
                UIGraphicsPushContext(context)
                manager.drawGlyphs(forGlyphRange: range, at: bounds.origin)
                UIGraphicsPopContext()
                #endif
                context.restoreGState()
            }
        }
    }

    static var defaults: TextAttributes {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        #if os(macOS)
        let font = NSFont.userFont(ofSize: 24) ?? .systemFont(ofSize: 24)
        let color = NSColor.systemRed.usingColorSpace(.sRGB) ?? .red
        #else
        let font = UIFont.standard.withSize(24)
        let color = UIColor.systemRed.resolvedColor(with: .current)
        #endif
        return [.font: font, .foregroundColor: color, .paragraphStyle: style]
    }

    private static let _manager: NSLayoutManager = {
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: 1e7, height: 1e7))
        container.widthTracksTextView = false
        container.heightTracksTextView = false
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        return manager
    }()

    nonisolated static func text(of model: AKAnnotation) -> NSAttributedString? {
        guard model.int("akVers") >= 1, case let .data(rtf)? = model["annotationTextRTF"] else { return nil }
        return _read(rtf)
    }

    static func typing(of model: AKAnnotation) -> TextAttributes {
        guard case let .data(rtf)? = model["typingAttributesRTF"], let sample = _read(rtf),
              sample.length > 0 else { return defaults }
        return sample.attributes(at: 0, effectiveRange: nil)
    }

    private nonisolated static func _read(_ rtf: Data) -> NSAttributedString? {
        let standard = NSTextScalingType.standard.rawValue
        return try? NSAttributedString(
            data: rtf,
            options: [.documentType: NSAttributedString.DocumentType.rtf, .sourceTextScaling: standard, .targetTextScaling: standard],
            documentAttributes: nil
        )
    }

    nonisolated static func rtf(_ text: NSAttributedString) -> Data? {
        try? text.data(
            from: NSRange(location: 0, length: text.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        )
    }

    static func write(_ string: String, into model: inout AKAnnotation) {
        let current = text(of: model)
        let attrs = current.flatMap { $0.length > 0 ? $0.attributes(at: 0, effectiveRange: nil) : nil } ?? typing(of: model)
        let text = NSAttributedString(string: string, attributes: attrs)
        model["annotationTextRTF"] = string.isEmpty ? nil : rtf(text).map { .data($0) }
        model["attributedString"] = string.isEmpty ? nil : .object(text)
    }

    static func layout(of annot: Annot) -> Layout? {
        guard let model = annot.akModel, model.kind?.holdsText == true, !MeasureArt.isMeasurement(annot),
              let text = text(of: model), text.length > 0 else { return nil }
        return layout(model, text: text, curve: annot.akArrow)
    }

    static func layout(_ model: AKAnnotation, text raw: NSAttributedString, curve: AKArrowCurve?) -> Layout? {
        guard let kind = model.kind else { return nil }
        let scale = model.scale
        let text = NSMutableAttributedString(attributedString: _scaled(raw, by: scale))
        if let color = model.color("foregroundColorSDR") {
            text.addAttribute(.foregroundColor, value: color.ns, range: NSRange(location: 0, length: text.length))
        }
        let rectangular = kind != .arrow
        let rect = model.rectangle
        guard let box = rectangular ? _box(model) : curve.map({ _label(model, text: text, curve: $0) }), box.width > 0, box.height >= 0
        else { return nil }
        let center = rectangular ? CGPoint(x: rect.midX, y: rect.midY) : CGPoint(x: box.midX, y: box.midY)
        let shape = _exclusion(model, box: box)
        let width = shape == nil ? min(box.width, _size(text).width) : box.width
        let first = text.attributes(at: 0, effectiveRange: nil)
        let line = _size(NSAttributedString(string: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz", attributes: first)).height
        guard line > 0 else { return nil }
        let limit = line * (box.height / line).rounded(.down)
        let originX = switch (shape == nil, (first[.paragraphStyle] as? NSParagraphStyle)?.alignment ?? .natural) {
        case (true, .left): box.minX
        case (true, .right): box.maxX - width
        default: center.x - width / 2
        }
        let fixed = model.flag("textIsFixedHeight")
        var height = line
        var clipped = false
        var bounced = false
        var seen: Set<CGFloat> = []
        for pass in (0 ... 9).reversed() where !clipped {
            let origin = CGPoint(x: originX, y: center.y - height / 2)
            let used = _typeset(text, container: CGSize(width: width, height: 1e7), exclusion: shape.map {
                _place($0, box: box, at: origin, height: height)
            }) { manager, _ in manager.usedRect(for: manager.textContainers[0]).height }
            var next = height
            var settled = false
            if abs(height / line - (used / line).rounded(.up)) < 0.0005 {
                settled = true
            } else if height < used {
                next = CGFloat(max(Int(((used - height) / line).rounded(.up)), 1)) * line + height
                if !seen.insert(next).inserted { bounced = true }
            } else if bounced {
                settled = true
            } else {
                next = height - CGFloat(max(Int(((height - used) / line).rounded(.up)), 1)) * line
                seen.insert(next)
            }
            clipped = settled && fixed && next > limit
            if pass == 0 || settled && !clipped { break }
            height = clipped ? limit : next
        }
        let bounds = CGRect(x: originX, y: center.y - height / 2, width: width, height: height)
        let container = CGSize(width: width.rounded(.up), height: height.rounded(.up))
        return Layout(
            text: text,
            bounds: bounds,
            container: container,
            exclusion: shape.map { _place($0, box: box, at: bounds.origin, height: height) },
            clip: rectangular ? bounds.intersection(rect) : bounds,
            clipped: clipped && raw.length > 0
        )
    }

    static func box(of model: AKAnnotation, curve: AKArrowCurve?) -> CGRect? {
        guard let kind = model.kind else { return nil }
        if kind != .arrow { return _box(model) }
        let text = text(of: model) ?? NSAttributedString()
        return curve.map { _label(model, text: _scaled(text, by: model.scale), curve: $0) }
    }

    private static func _box(_ model: AKAnnotation) -> CGRect {
        let pad = model.strokeWidth * 0.5 + model.scale * 2
        return model.rectangle.insetBy(dx: pad, dy: pad)
    }

    private static func _label(_ model: AKAnnotation, text: NSAttributedString, curve: AKArrowCurve) -> CGRect {
        let typing = _attributes(typing(of: model), by: model.scale)
        let trimmed = text.string.components(separatedBy: "\n")
            .map { $0.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression) }.joined(separator: "\n")
        let shown = text.length > 0 ? text : NSAttributedString(string: "fg", attributes: typing)
        let plain = NSAttributedString(string: trimmed.isEmpty ? "fg" : trimmed, attributes: typing)
        let full = _size(shown).width
        let sample = _size(plain)
        let spread = full - sample.width
        let base = model.strokeWidth * -1.5 * 0.5
        let (dx, dy) = (base + -5, base + -1)
        let wide = dx * -2 + sample.width
        let tall = dy * -2 + sample.height
        let span = tall > wide ? tall : wide
        let start = curve.start
        var box = CGRect(x: start.x - span * 0.5, y: start.y - tall * 0.5, width: span, height: tall)
        let back = CGPoint(x: start.x - curve.controls.0.x, y: start.y - curve.controls.0.y)
        let length = hypot(back.x, back.y)
        let u = length > 0 ? CGPoint(x: back.x / length, y: back.y / length) : .zero
        var angle = atan2(u.y, u.x)
        if angle < 0 { angle += 2 * .pi }
        if angle > .pi { angle = 2 * .pi - angle }
        let low = box.minX + box.height * 0.5, high = box.maxX - box.height * 0.5
        let lean = min(max(pow((angle + -0.7853981633974483) / 1.5707963267948966 * 2 + -1, 7), -1), 1)
        let right = min(max(lean + 1, 0), 1), left = min(max(1 - lean, 0), 1)
        let anchor: CGPoint
        let pads: (CGFloat, CGFloat)
        switch (shown.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle ?? .default).alignment {
        case .left:
            anchor = CGPoint(x: max(lean, 0) * (high - low) + low, y: box.midY)
            pads = (0, max(spread * left, 0))
        case .right:
            anchor = CGPoint(x: min(lean, 0) * (high - low) + high, y: box.midY)
            pads = (max(spread * right, 0), 0)
        default:
            let pad = max(min(right, left) * 0.5 * spread, 0)
            anchor = CGPoint(x: lean * 0.5 * (high - low) + start.x, y: start.y)
            pads = (pad, pad)
        }
        box = box.offsetBy(dx: start.x - anchor.x, dy: start.y - anchor.y)
        let reach = [
            u.x > 0 ? (start.x - box.minX) / u.x : u.x < 0 ? (start.x - box.maxX) / u.x : CGFloat.infinity,
            u.y > 0 ? (start.y - box.minY) / u.y : u.y < 0 ? (start.y - box.maxY) / u.y : CGFloat.infinity
        ].min() ?? 0
        if reach.isFinite { box = box.offsetBy(dx: reach * u.x, dy: reach * u.y) }
        box = CGRect(x: box.minX - pads.0, y: box.minY, width: box.width + pads.0 + pads.1, height: box.height)
        return box.insetBy(dx: -dx, dy: -dy)
    }

    private static func _exclusion(_ model: AKAnnotation, box: CGRect) -> CGPath? {
        let rect = model.rectangle
        switch model.kind {
        case .rect where model.cornerRadius > 0.0001:
            let radius = max(min(model.cornerRadius - model.strokeWidth * 0.5, box.width / 2, box.height / 2), 0)
            return CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil)
        case .oval, .speech:
            return CGPath(ellipseIn: box, transform: nil)
        case .polygon, .star, .heart, .triangle, .thought:
            guard let path = model.kind == .thought ? model.thought(bubbles: false) : model.outline, rect.width > 0 else { return nil }
            let frame = path.boundingBox
            let k = box.width / rect.width
            var map = CGAffineTransform(translationX: -frame.midX, y: -frame.midY)
                .concatenating(CGAffineTransform(scaleX: k, y: k))
                .concatenating(CGAffineTransform(translationX: frame.midX, y: frame.midY))
            return path.copy(using: &map)
        default:
            return nil
        }
    }

    private static func _place(_ shape: CGPath, box: CGRect, at origin: CGPoint, height: CGFloat) -> PlatformBezierPath {
        let path = CGMutablePath()
        path.addPath(shape)
        path.addRect(box.insetBy(dx: -1000, dy: -1000))
        var flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: -origin.x, ty: origin.y + height)
        let placed = path.copy(using: &flip) ?? path
        #if os(macOS)
        let out = NSBezierPath(path: placed)
        out.windingRule = .evenOdd
        #else
        let out = UIBezierPath(cgPath: placed)
        out.usesEvenOddFillRule = true
        #endif
        return out
    }

    @discardableResult
    private static func _typeset<T>(
        _ text: NSAttributedString,
        container size: CGSize,
        exclusion: PlatformBezierPath?,
        _ body: (NSLayoutManager, NSRange) -> T
    ) -> T {
        let storage = NSTextStorage(attributedString: text)
        let container = _manager.textContainers[0]
        container.size = size
        container.exclusionPaths = exclusion.map { [$0] } ?? []
        storage.addLayoutManager(_manager)
        defer { storage.removeLayoutManager(_manager) }
        return body(_manager, _manager.glyphRange(for: container))
    }

    private static func _size(_ text: NSAttributedString) -> CGSize {
        _typeset(text, container: CGSize(width: 1e7, height: 1e7), exclusion: nil) { manager, _ in
            manager.usedRect(for: manager.textContainers[0]).size
        }
    }

    private static func _scaled(_ text: NSAttributedString, by scale: CGFloat) -> NSAttributedString {
        guard scale > 0, abs(scale - 1) >= 0.0005 else { return text }
        let out = NSMutableAttributedString(attributedString: text)
        out.restyle(NSRange(location: 0, length: out.length)) { _attributes($0, by: scale) }
        return out
    }

    private static func _attributes(_ attrs: TextAttributes, by scale: CGFloat) -> TextAttributes {
        guard scale > 0, abs(scale - 1) >= 0.0005, let font = attrs[.font] as? PlatformFont else { return attrs }
        var out = attrs
        out[.font] = font.converted(toSize: font.pointSize * scale)
        return out
    }
}

#if os(macOS)
extension NSBezierPath {
    convenience init(path: CGPath) {
        if #available(macOS 14, *) {
            self.init(cgPath: path)
            return
        }
        self.init()
        var last = CGPoint.zero
        path.applyWithBlock { element in
            let p = element.pointee.points
            switch element.pointee.type {
            case .moveToPoint:
                move(to: p[0])
                last = p[0]
            case .addLineToPoint:
                line(to: p[0])
                last = p[0]
            case .addQuadCurveToPoint:
                let c1 = CGPoint(x: last.x + (p[0].x - last.x) * 2 / 3, y: last.y + (p[0].y - last.y) * 2 / 3)
                let c2 = CGPoint(x: p[1].x + (p[0].x - p[1].x) * 2 / 3, y: p[1].y + (p[0].y - p[1].y) * 2 / 3)
                curve(to: p[1], controlPoint1: c1, controlPoint2: c2)
                last = p[1]
            case .addCurveToPoint:
                curve(to: p[2], controlPoint1: p[0], controlPoint2: p[1])
                last = p[2]
            case .closeSubpath:
                close()
            @unknown default:
                break
            }
        }
    }
}
#endif

@MainActor
final class AKShapeTextTool: InlineTool {
    private(set) var editing: Annot?

    func open(_ annot: Annot, at hit: PageHit, editor: DocumentEditor) {
        guard let index = annot.page?.index else { return }
        var model = annot.akModel
        let text = model.flatMap(AKShapeText.text)
        let typing = model.map(AKShapeText.typing) ?? AKShapeText.defaults
        let attrs = text.flatMap { $0.length > 0 ? $0.attributes(at: 0, effectiveRange: nil) : nil } ?? typing
        let curve = annot.akArrow
        let place = { (string: String) -> CGRect in
            guard var shown = model else { return annot.akFrame }
            AKShapeText.write(string, into: &shown)
            model = shown
            return AKShapeText.box(of: shown, curve: curve) ?? annot.akFrame
        }
        let inline = InlineEditor(
            style: .multiline,
            text: text?.string ?? "",
            font: attrs[.font] as? PlatformFont ?? .standard,
            alignment: (attrs[.paragraphStyle] as? NSParagraphStyle)?.alignment ?? .natural,
            rect: place(text?.string ?? ""),
            page: index,
            look: InlineEditor.Look(color: attrs[.foregroundColor] as? PlatformColor ?? .black, background: nil, inset: .zero)
        )
        if annot.akKind == .arrow { inline.resize = { text, _ in place(text.string) } }
        editing = annot
        editor.redraw(page: index)
        edit(inline, editor: editor, selecting: false) { [weak self, weak editor] inline in
            guard let self, let editor else { return }
            editing = nil
            commit(inline.text, on: annot, editor: editor)
            editor.redraw(page: index)
        }
        field?.press(hit.event)
    }

    func draw(on page: Page, in context: CGContext) {
        guard let editing, editing.page == page, let art = AnnotationArt.drawer(for: editing, text: false) else { return }
        context.saveGState()
        art(context)
        context.restoreGState()
    }

    func commit(_ string: String, on annot: Annot, editor: DocumentEditor) {
        Properties.change(annot, editor: editor, name: String(localized: "Edit Text")) {
            guard var model = $0.akDraft else { return }
            AKShapeText.write(string, into: &model)
            $0.contents = string
            AKExtras.place(model, on: $0)
        }
    }
}
