import Foundation

enum AKBookmarks {
    private static let bookmarks = _preview("Bookmarks")
    private static let pageIndex = _preview("PageIndex")
    private static let uuid = _preview("UUID")

    static func read(_ xmp: Data?) -> [Int] {
        guard let (_, root) = XMP.open(xmp) else { return [] }
        return XMP.find(bookmarks, in: root).flatMap { XMP.find(pageIndex, in: $0) }.compactMap { node in
            node.stringValue.flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        }
    }

    static func write(_ pages: IndexSet, into xmp: Data?) -> Data? {
        let items = pages.map { XMP.Value.resource([(pageIndex, .text(String($0))), (uuid, .text(UUID().uuidString))]) }
        return XMP.write([(bookmarks, items.isEmpty ? nil : .seq(items))], into: xmp)
    }

    private static func _preview(_ local: String) -> XMP.Name {
        XMP.Name(prefix: "apple-preview", local: local, uri: "http://ns.apple.com/Preview/1.0/")
    }
}
