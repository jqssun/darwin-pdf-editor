import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

@MainActor
struct Clipboard {
    static let general = Clipboard()

    #if os(macOS)
    private var board: NSPasteboard {
        .general
    }

    func contains(_ types: [String]) -> Bool {
        board.availableType(from: types.map { NSPasteboard.PasteboardType($0) }) != nil
    }

    func data(_ type: String) -> Data? {
        board.data(forType: NSPasteboard.PasteboardType(type))
    }

    func value(_ type: String) -> Any? {
        board.propertyList(forType: NSPasteboard.PasteboardType(type))
    }

    var string: String? {
        board.string(forType: .string)
    }

    var imageFiles: [URL] {
        board.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true, .urlReadingContentsConformToTypes: [UTType.image.identifier]]
        ) as? [URL] ?? []
    }

    var hasImageFiles: Bool {
        !imageFiles.isEmpty
    }

    var link: String? {
        string
    }

    var image: NSImage? {
        NSImage(pasteboard: board)
    }

    var hasImage: Bool {
        NSImage.canInit(with: board)
    }

    var imageTypes: [String] {
        NSImage.imageTypes.filter { UTType($0)?.conforms(to: .image) == true }
    }

    func write(_ items: [[(String, Any)]]) {
        let made = items.map { values in
            let item = NSPasteboardItem()
            for (type, value) in values {
                let key = NSPasteboard.PasteboardType(type)
                switch value {
                case let data as Data: item.setData(data, forType: key)
                case let text as String: item.setString(text, forType: key)
                default: item.setPropertyList(value, forType: key)
                }
            }
            return item
        }
        board.clearContents()
        board.writeObjects(made)
    }
    #else
    private var board: UIPasteboard {
        .general
    }

    func contains(_ types: [String]) -> Bool {
        board.contains(pasteboardTypes: types)
    }

    func data(_ type: String) -> Data? {
        board.data(forPasteboardType: type)
    }

    func value(_ type: String) -> Any? {
        board.value(forPasteboardType: type)
    }

    var string: String? {
        board.string
    }

    var imageFiles: [URL] {
        (board.urls ?? []).filter {
            $0.isFileURL && (try? $0.resourceValues(forKeys: [.contentTypeKey]))?.contentType?.conforms(to: .image) == true
        }
    }

    var hasImageFiles: Bool {
        board.contains(pasteboardTypes: [UTType.fileURL.identifier])
    }

    var link: String? {
        board.contains(pasteboardTypes: [UTType.url.identifier]) ? board.string : nil
    }

    var image: UIImage? {
        board.image
    }

    var hasImage: Bool {
        board.hasImages
    }

    var imageData: [Data] {
        (0 ..< board.numberOfItems).compactMap { index in
            imageTypes.lazy.compactMap { board.data(forPasteboardType: $0, inItemSet: IndexSet(integer: index))?.first as? Data }.first
        }
    }

    var imageTypes: [String] {
        [UTType.png, .jpeg, .tiff, .heic, .gif, .bmp, .image].map(\.identifier)
    }

    func write(_ items: [[(String, Any)]]) {
        board.setItems(items.map { Dictionary($0) { $1 } })
    }
    #endif

    func write(_ string: String) {
        write([[(UTType.utf8PlainText.identifier, string)]])
    }
}
