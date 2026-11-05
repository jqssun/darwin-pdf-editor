import Foundation

@MainActor
enum BookmarkCommands {
    static var nodes: [MenuNode] {
        [.command(String(localized: "Add Bookmark"), #selector(ReaderController.addBookmark(_:)), key: "d", symbol: "bookmark")]
    }
}

extension ReaderController {
    @objc func addBookmark(_ sender: Any?) {
        guard let editor = model.editor else { return }
        editor.setBookmarks(editor.doc.bookmarks.union([model.currentPage]))
    }
}
