#if os(macOS)
import AppKit
#else
import UIKit
#endif

struct TextPlacement: Equatable {
    var left: CGFloat
    var top: CGFloat
    var width: CGFloat?
    var angle: CGFloat
    var vertical = false
    var ascent: CGFloat?
}

extension TextPlacement {
    init(from start: CGPoint, to end: CGPoint, on page: Page) {
        let angle = CGFloat(page.rotation) * .pi / 180
        let back = CGAffineTransform(rotationAngle: -angle)
        let rect = CGRect(corners: start.applying(back), end.applying(back))
        self.init(left: rect.minX, top: rect.maxY, width: rect.width > 8 ? rect.width : nil, angle: angle)
    }

    init(centering text: NSAttributedString, at point: CGPoint, width: CGFloat?, angle: CGFloat, vertical: Bool) {
        let size = ContentEditing.size(of: text, width: width, vertical: vertical)
        let flow = vertical ? CGSize(width: size.height, height: size.width) : size
        let local = point.applying(CGAffineTransform(rotationAngle: -angle))
        self.init(left: local.x - flow.width / 2, top: local.y + flow.height / 2, width: width, angle: angle, vertical: vertical)
    }
}

enum ContentEditing {
    static func text(
        _ text: NSAttributedString,
        replacing block: ContentTextBlock?,
        in content: PageContent,
        at place: TextPlacement
    ) throws {
        try texts([(text, block, place)], in: content)
    }

    static func texts(_ edits: [(text: NSAttributedString, block: ContentTextBlock?, place: TextPlacement)], in content: PageContent) throws {
        var builder = PageBuilder(content)
        for edit in edits {
            let keys = Set(edit.block?.glyphs.map(\.key) ?? [])
            let first = content.glyphs.first { keys.contains($0.key) }?.key.op
            if let block = edit.block { builder.remove(block.glyphs) }
            guard let laid = try _laid(edit.text, at: edit.place, skew: edit.block?.skew ?? 0, into: &builder) else { continue }
            if let first, builder.place(laid.form, ctm: laid.ctm, at: first) { continue }
            builder.appended += _draw(builder.xobject(laid.form, prefix: "Form"), ctm: laid.ctm)
        }
        try builder.build()
    }

    static func drawn(
        _ text: NSAttributedString,
        at place: TextPlacement,
        skew: CGFloat = 0,
        into builder: inout PageBuilder
    ) throws -> Data {
        guard let laid = try _laid(text, at: place, skew: skew, into: &builder) else { return Data() }
        return _draw(builder.xobject(laid.form, prefix: "Form"), ctm: laid.ctm)
    }

    private static func _laid(_ text: NSAttributedString, at place: TextPlacement, skew: CGFloat, into builder: inout PageBuilder) throws
        -> (form: PDFValue, ctm: CGAffineTransform)?
    {
        guard !text.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let layout = try _form(text, width: place.width, vertical: place.vertical, into: &builder)
        let orient = CGAffineTransform(rotationAngle: place.vertical ? .pi / 2 : 0)
        let anchor = layout.anchor.applying(orient)
        let baseline = place.top - (place.ascent ?? layout.ascent)
        let matrix = orient
            .concatenating(CGAffineTransform(translationX: place.left - anchor.x, y: baseline - anchor.y))
            .concatenating(CGAffineTransform(a: 1, b: 0, c: skew, d: 1, tx: -skew * baseline, ty: 0))
            .concatenating(CGAffineTransform(rotationAngle: place.angle))
        return (layout.form, matrix)
    }

    static func without(_ glyphs: [ContentGlyph], in content: PageContent) throws {
        var builder = PageBuilder(content)
        builder.remove(glyphs)
        try builder.build()
    }

    static func size(of text: NSAttributedString, width: CGFloat?, vertical: Bool = false) -> CGSize {
        let open = CGFloat.greatestFiniteMagnitude
        let box = vertical ? CGSize(width: open, height: width ?? open) : CGSize(width: width ?? open, height: open)
        let fit = _fit(text, in: box, vertical: vertical)
        return vertical
            ? CGSize(width: ceil(fit.width) + 2, height: width ?? ceil(fit.height) + 1)
            : CGSize(width: width ?? ceil(fit.width) + 1, height: ceil(fit.height) + 2)
    }

    static func minWidth(of text: NSAttributedString) -> CGFloat {
        ceil(_fit(text, in: CGSize(width: 1, height: CGFloat.greatestFiniteMagnitude)).width)
    }

    static func delete(_ image: ContentImage, in content: PageContent) throws {
        var builder = PageBuilder(content)
        builder.dropped.insert(image.key)
        try builder.build()
    }

    static func transform(_ image: ContentImage, to ctm: CGAffineTransform, in content: PageContent) throws {
        var builder = PageBuilder(content)
        _swap(image, for: image.ref, ctm: ctm, into: &builder)
        try builder.build()
    }

    static func move(_ image: ContentImage, to frame: CGRect, in content: PageContent) throws {
        try transform(image, to: moved(image.ctm, to: frame), in: content)
    }

    static func place(_ picture: CGImage, frame: CGRect, replacing image: ContentImage?, in content: PageContent) throws {
        var builder = PageBuilder(content)
        guard let object = ImageCodec.xobject(picture, into: &builder) else { throw PDFFileReader.Unsupported() }
        let turn = CGFloat(content.rotation) * .pi / 180
        let upright = turn.truncatingRemainder(dividingBy: .pi) != 0
        let size = upright ? CGSize(width: frame.height, height: frame.width) : frame.size
        let ctm = CGAffineTransform(scaleX: size.width, y: size.height)
            .concatenating(CGAffineTransform(translationX: -size.width / 2, y: -size.height / 2))
            .concatenating(CGAffineTransform(rotationAngle: turn))
            .concatenating(CGAffineTransform(translationX: frame.midX, y: frame.midY))
        if let image {
            _swap(image, for: object, ctm: ctm, into: &builder)
        } else {
            builder.appended = _draw(builder.xobject(object, prefix: "Im"), ctm: ctm)
        }
        try builder.build()
    }

    static func crop(_ image: ContentImage, placed ctm: CGAffineTransform, to area: CGRect, in content: PageContent) throws {
        var builder = PageBuilder(content)
        let unit = area.applying(ctm.inverted()).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard !unit.isEmpty, let part = ImageCodec.cropped(image, in: content, to: unit, into: &builder) else {
            throw PDFFileReader.Unsupported()
        }
        let kept = CGAffineTransform(a: part.unit.width, b: 0, c: 0, d: part.unit.height, tx: part.unit.minX, ty: part.unit.minY)
        _swap(image, for: part.object, ctm: kept.concatenating(ctm), into: &builder)
        try builder.build()
    }

    static func clip(_ images: [ContentImage], in content: PageContent) -> Data {
        let body = images.indices.reduce(into: Data()) { $0.append(_draw("Im\($1)", ctm: images[$1].ctm, fill: images[$1].mask)) }
        return PDFStore.page(content.cropBox, content: body) { target in
            var objects: [String: PDFValue] = [:]
            for (index, image) in images.enumerated() {
                objects["Im\(index)"] = target.copy(image.ref, from: content.store)
            }
            return ["XObject": .dict(objects)]
        }
    }

    static func paste(_ clip: PageContent, by offset: CGPoint, in content: PageContent) throws {
        var builder = PageBuilder(content)
        let shift = CGAffineTransform(translationX: offset.x, y: offset.y)
        for image in clip.images {
            let name = builder.xobject(builder.copy(image.ref, from: clip.store), prefix: "Im")
            builder.appended.append(_draw(name, ctm: image.ctm.concatenating(shift), fill: image.mask))
        }
        try builder.build()
    }

    static func rotated(_ ctm: CGAffineTransform, by angle: CGFloat) -> CGAffineTransform {
        let frame = CGRect(x: 0, y: 0, width: 1, height: 1).applying(ctm)
        return ctm.concatenating(CGAffineTransform(translationX: -frame.midX, y: -frame.midY))
            .concatenating(CGAffineTransform(rotationAngle: angle))
            .concatenating(CGAffineTransform(translationX: frame.midX, y: frame.midY))
    }

    static func moved(_ ctm: CGAffineTransform, to frame: CGRect) -> CGAffineTransform {
        let old = CGRect(x: 0, y: 0, width: 1, height: 1).applying(ctm)
        return ctm.concatenating(CGAffineTransform(translationX: -old.minX, y: -old.minY))
            .concatenating(CGAffineTransform(scaleX: frame.width / max(old.width, 0.01), y: frame.height / max(old.height, 0.01)))
            .concatenating(CGAffineTransform(translationX: frame.minX, y: frame.minY))
    }

    private static func _draw(_ name: String, ctm: CGAffineTransform, fill: CGColor? = nil) -> Data {
        Data("q\n\(fill.map(_fill) ?? "")\(ctm.operands) cm\n/\(name) Do\nQ\n".utf8)
    }

    private static func _swap(_ image: ContentImage, for object: PDFValue, ctm: CGAffineTransform, into builder: inout PageBuilder) {
        builder.dropped.insert(image.key)
        guard !builder.place(object, ctm: ctm, at: image.key) else { return }
        builder.appended = _placed(builder.xobject(object, prefix: "Im"), like: image, ctm: ctm, into: &builder)
    }

    private static func _placed(_ name: String, like image: ContentImage, ctm: CGAffineTransform, into builder: inout PageBuilder) -> Data {
        let tags = image.oc.map { builder.resource($0, kind: "Properties", prefix: "OC") }
        var out = Data(tags.map { "/OC /\($0) BDC\n" }.joined().utf8)
        out.append(_draw(name, ctm: ctm, fill: image.mask))
        out.append(contentsOf: Array(String(repeating: "EMC\n", count: tags.count).utf8))
        return out
    }

    private static func _fill(_ color: CGColor) -> String {
        let parts = (color.components ?? []).dropLast()
        let values = parts.map { PDFValue.format($0) }.joined(separator: " ")
        return switch (color.colorSpace?.model, parts.count) {
        case (.monochrome, 1): "\(values) g\n"
        case (.rgb, 3): "\(values) rg\n"
        case (.cmyk, 4): "\(values) k\n"
        default: ""
        }
    }

    private static func _fit(_ text: NSAttributedString, in box: CGSize, vertical: Bool = false) -> CGSize {
        CTFramesetterSuggestFrameSizeWithConstraints(
            CTFramesetterCreateWithAttributedString(text),
            CFRange(),
            _progression(vertical),
            box,
            nil
        )
    }

    private static func _progression(_ vertical: Bool) -> CFDictionary? {
        vertical ? [kCTFrameProgressionAttributeName: CTFrameProgression.rightToLeft.rawValue] as CFDictionary : nil
    }

    private static func _form(_ text: NSAttributedString, width: CGFloat?, vertical: Bool, into builder: inout PageBuilder) throws
        -> (form: PDFValue, ascent: CGFloat, anchor: CGPoint)
    {
        let string = NSMutableAttributedString(attributedString: text)
        let whole = NSRange(location: 0, length: string.length)
        if vertical {
            string.addAttribute(.verticalGlyphForm, value: true, range: whole)
            string.enumerateAttribute(.paragraphStyle, in: whole) { value, range, _ in
                guard let style = (value as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle, style.minimumLineHeight > 0,
                      let font = string.attribute(.font, at: range.location, effectiveRange: nil) as? PlatformFont else { return }
                style.minimumLineHeight = max(1, style.minimumLineHeight - font.leading)
                style.maximumLineHeight = max(1, style.maximumLineHeight - font.leading)
                string.addAttribute(.paragraphStyle, value: style, range: range)
            }
        }
        let size = size(of: string, width: width, vertical: vertical)
        let setter = CTFramesetterCreateWithAttributedString(string)
        let frame = CTFramesetterCreateFrame(
            setter,
            CFRange(),
            CGPath(rect: CGRect(origin: .zero, size: size), transform: nil),
            _progression(vertical)
        )
        var origin = CGPoint.zero
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 1), &origin)
        guard let form = Appearance.form(CGRect(origin: .zero, size: size), in: builder.store, draw: { context in
            context.textMatrix = .identity
            CTFrameDraw(frame, context)
        }) else { throw PDFFileReader.Unsupported() }
        return (
            form,
            vertical ? size.width - origin.x : size.height - origin.y,
            vertical ? CGPoint(x: origin.x, y: size.height) : CGPoint(x: 0, y: origin.y)
        )
    }
}
