import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

enum ContentClip {
    case images(PageContent)
    case picture(CGImage, size: CGSize)
    case text(NSAttributedString, width: CGFloat?, angle: CGFloat?, vertical: Bool = false)
}

@MainActor
enum ContentClipboard {
    private static let imagesType = "app.mlop.pdfeditor.images"
    private static let widthType = "app.mlop.pdfeditor.text-width"
    private static let rtfType = UTType.rtf.identifier
    private static let stringType = UTType.utf8PlainText.identifier

    static func write(_ image: ContentImage, in content: PageContent) {
        var item: [(String, Any)] = [(imagesType, ContentEditing.clip([image], in: content))]
        if let png = ImageCodec.picture(image, in: content)?.data(as: .png) { item.append((UTType.png.identifier, png)) }
        Clipboard.general.write([item])
    }

    static func write(_ text: NSAttributedString, width: CGFloat?) {
        var item: [(String, Any)] = []
        if let rtf = text.rtf { item.append((rtfType, rtf)) }
        item.append((stringType, text.string))
        if let width { item.append((widthType, Double(width))) }
        Clipboard.general.write([item])
    }

    static var canRead: Bool {
        Clipboard.general.contains([imagesType, rtfType, stringType] + Clipboard.general.imageTypes) || Clipboard.general.hasImageFiles
    }

    static var hasText: Bool {
        Clipboard.general.contains([stringType])
    }

    static func read() -> ContentClip? {
        if let data = Clipboard.general.data(imagesType), let content = try? PageContent(data: data), !content.images.isEmpty {
            return .images(content)
        }
        let image = Clipboard.general.imageFiles.first.flatMap(PlatformImage.init(contentsOf:))
            ?? Clipboard.general.imageTypes.first { Clipboard.general.contains([$0]) }.flatMap(Clipboard.general.data).flatMap(PlatformImage.init(data:))
        if let picture = image.flatMap(picture) { return .picture(picture.image, size: picture.size) }
        let options: [NSAttributedString.DocumentReadingOptionKey: Any] = [.documentType: NSAttributedString.DocumentType.rtf]
        let text = Clipboard.general.data(rtfType).flatMap { try? NSAttributedString(data: $0, options: options, documentAttributes: nil) }
            ?? Clipboard.general.string.map { NSAttributedString(string: $0) }
        guard let text, !text.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let width = Clipboard.general.value(widthType) as? Double
        return .text(text, width: width.map { CGFloat($0) }, angle: nil)
    }

    static func plain(style: ContentTextStyle) -> ContentClip? {
        guard let string = Clipboard.general.string, !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        return .text(NSAttributedString(string: string, attributes: style.attributes), width: nil, angle: nil)
    }

    static func picture(_ image: PlatformImage) -> (image: CGImage, size: CGSize)? {
        image.bitmap.map { ($0, image.size) }
    }
}
