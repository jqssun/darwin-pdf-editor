#if os(iOS)
import UIKit
import UniformTypeIdentifiers

@MainActor
struct Clipboard {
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
}
#endif
