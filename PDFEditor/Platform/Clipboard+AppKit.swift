#if os(macOS)
import AppKit
import UniformTypeIdentifiers

@MainActor
struct Clipboard {
    private let board: NSPasteboard

    init(_ board: NSPasteboard = .general) {
        self.board = board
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

    var imageData: [Data] {
        let types = NSImage.imageTypes.map { NSPasteboard.PasteboardType($0) }
        return (board.pasteboardItems ?? []).compactMap { item in item.availableType(from: types).flatMap(item.data(forType:)) }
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
}
#endif
