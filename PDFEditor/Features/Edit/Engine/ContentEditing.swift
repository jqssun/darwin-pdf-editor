import AppKit

enum ContentEditing {
    static func text(
        _ text: NSAttributedString,
        replacing block: ContentTextBlock?,
        in content: PageContent,
        left: CGFloat,
        top: CGFloat?,
        width: CGFloat?,
        angle: CGFloat
    ) throws -> Data {
        var builder = PageBuilder(content)
        if let block { builder.remove(block.glyphs) }
        if !text.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let vertical = block?.vertical ?? false
            let layout = try _form(text, width: width, vertical: vertical, into: &builder)
            let orient = CGAffineTransform(rotationAngle: vertical ? .pi / 2 : 0)
            let anchor = layout.anchor.applying(orient)
            let baseline = block?.lines.first?.baseline ?? (top ?? 0) - (layout.height - layout.anchor.y)
            let skew = block?.skew ?? 0
            let matrix = orient
                .concatenating(CGAffineTransform(translationX: left - anchor.x, y: baseline - anchor.y))
                .concatenating(CGAffineTransform(a: 1, b: 0, c: skew, d: 1, tx: -skew * baseline, ty: 0))
                .concatenating(CGAffineTransform(rotationAngle: angle))
            builder.appended = _draw(layout.name, ctm: matrix)
        }
        return try builder.build()
    }

    static func text(_ text: NSAttributedString, centeredAt point: CGPoint, width: CGFloat?, angle: CGFloat, in content: PageContent) throws
        -> Data
    {
        let size = size(of: text, width: width)
        let local = point.applying(CGAffineTransform(rotationAngle: -angle))
        return try self.text(
            text,
            replacing: nil,
            in: content,
            left: local.x - size.width / 2,
            top: local.y + size.height / 2,
            width: width,
            angle: angle
        )
    }

    static func without(_ glyphs: [ContentGlyph], in content: PageContent) throws -> Data {
        var builder = PageBuilder(content)
        builder.remove(glyphs)
        return try builder.build()
    }

    static func size(of text: NSAttributedString, width: CGFloat?, vertical: Bool = false) -> CGSize {
        let setter = CTFramesetterCreateWithAttributedString(text)
        let open = CGFloat.greatestFiniteMagnitude
        let fit = CTFramesetterSuggestFrameSizeWithConstraints(
            setter,
            CFRange(),
            _progression(vertical),
            vertical ? CGSize(width: open, height: width ?? open) : CGSize(width: width ?? open, height: open),
            nil
        )
        return vertical
            ? CGSize(width: ceil(fit.width) + 2, height: width ?? ceil(fit.height) + 1)
            : CGSize(width: width ?? ceil(fit.width) + 1, height: ceil(fit.height) + 2)
    }

    static func delete(_ image: ContentImage, in content: PageContent) throws -> Data {
        var builder = PageBuilder(content)
        builder.dropped.insert(image.key)
        return try builder.build()
    }

    static func transform(_ image: ContentImage, to ctm: CGAffineTransform, in content: PageContent) throws -> Data {
        var builder = PageBuilder(content)
        builder.dropped.insert(image.key)
        let name = builder.xobject(builder.copy(image.ref), prefix: "Im")
        builder.appended = _draw(name, ctm: ctm)
        return try builder.build()
    }

    static func place(_ picture: CGImage, frame: CGRect, replacing image: ContentImage?, in content: PageContent) throws -> Data {
        var builder = PageBuilder(content)
        if let image { builder.dropped.insert(image.key) }
        guard let object = ImageCodec.xobject(picture, into: &builder) else { throw PDFFileReader.Unsupported() }
        let name = builder.xobject(object, prefix: "Im")
        let turn = CGFloat(content.rotation) * .pi / 180
        let upright = turn.truncatingRemainder(dividingBy: .pi) != 0
        let size = upright ? CGSize(width: frame.height, height: frame.width) : frame.size
        let ctm = CGAffineTransform(scaleX: size.width, y: size.height)
            .concatenating(CGAffineTransform(translationX: -size.width / 2, y: -size.height / 2))
            .concatenating(CGAffineTransform(rotationAngle: turn))
            .concatenating(CGAffineTransform(translationX: frame.midX, y: frame.midY))
        builder.appended = _draw(name, ctm: ctm)
        return try builder.build()
    }

    static func crop(_ image: ContentImage, placed ctm: CGAffineTransform, to area: CGRect, in content: PageContent) throws -> Data {
        var builder = PageBuilder(content)
        builder.dropped.insert(image.key)
        let unit = area.applying(ctm.inverted()).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard !unit.isEmpty, let part = ImageCodec.cropped(image, in: content, to: unit, into: &builder) else {
            throw PDFFileReader.Unsupported()
        }
        let name = builder.xobject(part.object, prefix: "Im")
        let kept = CGAffineTransform(a: part.unit.width, b: 0, c: 0, d: part.unit.height, tx: part.unit.minX, ty: part.unit.minY)
        builder.appended = _draw(name, ctm: kept.concatenating(ctm))
        return try builder.build()
    }

    static func clip(_ images: [ContentImage], in content: PageContent) -> Data {
        var writer = PDFFileWriter()
        var objects: [String: PDFValue] = [:]
        var body = Data()
        for (index, image) in images.enumerated() {
            objects["Im\(index)"] = writer.copy(image.ref, from: content.reader)
            body.append(_draw("Im\(index)", ctm: image.ctm))
        }
        return writer.page(box: content.cropBox, resources: ["XObject": .dict(objects)], content: body)
    }

    static func paste(_ clip: PageContent, by offset: CGPoint, in content: PageContent) throws -> Data {
        var builder = PageBuilder(content)
        let shift = CGAffineTransform(translationX: offset.x, y: offset.y)
        for image in clip.images {
            let name = builder.xobject(builder.copy(image.ref, from: clip.reader), prefix: "Im")
            builder.appended.append(_draw(name, ctm: image.ctm.concatenating(shift)))
        }
        return try builder.build()
    }

    static func clamped(_ frame: CGRect, in box: CGRect) -> CGRect {
        var out = frame.width > box.width || frame.height > box.height ? fitted(frame.size, in: box) : frame
        out.origin.x = min(max(out.minX, box.minX), box.maxX - out.width)
        out.origin.y = min(max(out.minY, box.minY), box.maxY - out.height)
        return out
    }

    static func fitted(_ size: CGSize, in rect: CGRect) -> CGRect {
        let scale = min(rect.width / max(size.width, 1), rect.height / max(size.height, 1))
        let fit = CGSize(width: size.width * scale, height: size.height * scale)
        return CGRect(x: rect.midX - fit.width / 2, y: rect.midY - fit.height / 2, width: fit.width, height: fit.height)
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

    private static func _draw(_ name: String, ctm: CGAffineTransform) -> Data {
        Data("q\n\(_cm(ctm))/\(name) Do\nQ\n".utf8)
    }

    private static func _cm(_ m: CGAffineTransform) -> String {
        [m.a, m.b, m.c, m.d, m.tx, m.ty].map { PDFValue.format($0) }.joined(separator: " ") + " cm\n"
    }

    private static func _progression(_ vertical: Bool) -> CFDictionary? {
        vertical ? [kCTFrameProgressionAttributeName: CTFrameProgression.rightToLeft.rawValue] as CFDictionary : nil
    }

    private static func _form(_ text: NSAttributedString, width: CGFloat?, vertical: Bool, into builder: inout PageBuilder) throws
        -> (name: String, height: CGFloat, anchor: CGPoint)
    {
        let string = NSMutableAttributedString(attributedString: text)
        let whole = NSRange(location: 0, length: string.length)
        if vertical {
            string.addAttribute(.verticalGlyphForm, value: true, range: whole)
            // coretext adds font leading between vertical lines on top of fixed line height
            string.enumerateAttribute(.paragraphStyle, in: whole) { value, range, _ in
                guard let style = (value as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle, style.minimumLineHeight > 0,
                      let font = string.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont else { return }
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
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: size)
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: &box, nil) else {
            throw PDFFileReader.Unsupported()
        }
        context.beginPDFPage(nil)
        context.textMatrix = .identity
        CTFrameDraw(frame, context)
        context.endPDFPage()
        context.closePDF()
        let reader = try PDFFileReader(data: data as Data)
        guard let page = reader.pages.first else { throw PDFFileReader.Unsupported() }
        let contents = reader.resolve(page["Contents"])
        var body = Data()
        for part in contents.array ?? [contents] where part != .null {
            try body.append(reader.decoded(part))
            body.append(0x0A)
        }
        let resources = builder.copy(page["Resources"] ?? .dict([:]), from: reader)
        let form = PDFValue.stream([
            "Type": .name("XObject"), "Subtype": .name("Form"), "Filter": .name("FlateDecode"),
            "BBox": .array([.int(0), .int(0), .real(size.width), .real(size.height)]), "Resources": resources
        ], PDFFileReader.deflate(body))
        return (
            builder.xobject(form, prefix: "Form"),
            size.height,
            vertical ? CGPoint(x: origin.x, y: size.height) : CGPoint(x: 0, y: origin.y)
        )
    }
}
