import AppKit
import UniformTypeIdentifiers

enum ContentClip {
    case images(PageContent)
    case picture(CGImage, size: CGSize)
    case text(NSAttributedString, width: CGFloat?, angle: CGFloat?)
}

extension NSPasteboard.PasteboardType {
    static let contentImages = Self("app.mlop.pdfeditor.images")
    static let contentTextWidth = Self("app.mlop.pdfeditor.text-width")
}

enum ContentClipboard {
    static func write(_ image: ContentImage, in content: PageContent, to pasteboard: NSPasteboard) {
        let item = NSPasteboardItem()
        item.setData(ContentEditing.clip([image], in: content), forType: .contentImages)
        if let png = ImageCodec.picture(image, in: content)?.data(as: .png) { item.setData(png, forType: .png) }
        _write(item, to: pasteboard)
    }

    static func write(_ text: NSAttributedString, width: CGFloat?, to pasteboard: NSPasteboard) {
        let item = NSPasteboardItem()
        if let rtf = text.rtf(from: NSRange(location: 0, length: text.length)) { item.setData(rtf, forType: .rtf) }
        item.setString(text.string, forType: .string)
        if let width { item.setPropertyList(Double(width), forType: .contentTextWidth) }
        _write(item, to: pasteboard)
    }

    static func canRead(_ pasteboard: NSPasteboard) -> Bool {
        pasteboard.availableType(from: [.contentImages, .rtf, .string] + _imageTypes) != nil || !_files(pasteboard).isEmpty
    }

    static func hasText(_ pasteboard: NSPasteboard) -> Bool {
        pasteboard.availableType(from: [.string]) != nil
    }

    /// own clips, then pictures before text
    static func read(_ pasteboard: NSPasteboard) -> ContentClip? {
        if let data = pasteboard.data(forType: .contentImages), let content = try? PageContent(data: data), !content.images.isEmpty {
            return .images(content)
        }
        let image = _files(pasteboard).first.flatMap(NSImage.init(contentsOf:))
            ?? pasteboard.availableType(from: _imageTypes).flatMap(pasteboard.data(forType:)).flatMap(NSImage.init(data:))
        if let picture = image.flatMap(picture) { return .picture(picture.image, size: picture.size) }
        let text = pasteboard.data(forType: .rtf).flatMap { NSAttributedString(rtf: $0, documentAttributes: nil) }
            ?? pasteboard.string(forType: .string).map { NSAttributedString(string: $0) }
        guard let text, !text.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let width = pasteboard.propertyList(forType: .contentTextWidth) as? Double
        return .text(text, width: width.map { CGFloat($0) }, angle: nil)
    }

    static func plain(_ pasteboard: NSPasteboard, style: ContentTextStyle) -> ContentClip? {
        guard let string = pasteboard.string(forType: .string), !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        return .text(NSAttributedString(string: string, attributes: style.attributes), width: nil, angle: nil)
    }

    static func picture(_ image: NSImage) -> (image: CGImage, size: CGSize)? {
        image.cgImage(forProposedRect: nil, context: nil, hints: nil).map { ($0, image.size) }
    }

    private static var _imageTypes: [NSPasteboard.PasteboardType] {
        NSImage.imageTypes.filter { UTType($0)?.conforms(to: .image) == true }.map { NSPasteboard.PasteboardType($0) }
    }

    private static func _files(_ pasteboard: NSPasteboard) -> [URL] {
        pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true, .urlReadingContentsConformToTypes: [UTType.image.identifier]]
        ) as? [URL] ?? []
    }

    private static func _write(_ item: NSPasteboardItem, to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        pasteboard.writeObjects([item])
    }
}
