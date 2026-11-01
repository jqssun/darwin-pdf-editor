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
            let layout = try _form(text, width: width, into: &builder)
            let baseline = block?.lines.first?.baseline ?? (top ?? 0) - (layout.height - layout.baseline)
            let matrix = CGAffineTransform(translationX: left, y: baseline - layout.baseline)
                .concatenating(CGAffineTransform(rotationAngle: angle))
            builder.appended = Data("q\n\(_cm(matrix))/\(layout.name) Do\nQ\n".utf8)
        }
        return try builder.build()
    }

    static func size(of text: NSAttributedString, width: CGFloat?) -> CGSize {
        let setter = CTFramesetterCreateWithAttributedString(text)
        let fit = CTFramesetterSuggestFrameSizeWithConstraints(
            setter,
            CFRange(),
            nil,
            CGSize(
                width: width ?? .greatestFiniteMagnitude,
                height: .greatestFiniteMagnitude
            ),
            nil
        )
        return CGSize(width: width ?? ceil(fit.width) + 1, height: ceil(fit.height) + 2)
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

    private static func _form(_ text: NSAttributedString, width: CGFloat?, into builder: inout PageBuilder) throws
        -> (name: String, height: CGFloat, baseline: CGFloat)
    {
        let size = size(of: text, width: width)
        let setter = CTFramesetterCreateWithAttributedString(text)
        let frame = CTFramesetterCreateFrame(setter, CFRange(), CGPath(rect: CGRect(origin: .zero, size: size), transform: nil), nil)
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
        return (builder.xobject(form, prefix: "Form"), size.height, origin.y)
    }
}
