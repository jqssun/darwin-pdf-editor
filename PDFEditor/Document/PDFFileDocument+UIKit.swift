#if os(iOS)
import UIKit

final class PDFFileDocument: UIDocument, @unchecked Sendable {
    nonisolated(unsafe) var data: Data?
    nonisolated(unsafe) var doc: Doc?
    nonisolated(unsafe) private(set) var failure: Error?
    nonisolated(unsafe) private(set) var edits = 0
    nonisolated(unsafe) private var _saved = Data()
    nonisolated(unsafe) private var _checkpoint = false
    @MainActor weak var reader: ReaderController?

    override func load(fromContents contents: Any, ofType typeName: String?) throws {
        let data = contents as? Data ?? Data()
        try _load(data)
        _saved = data
        edits = 0
    }

    override func contents(forType typeName: String) throws -> Any {
        let data = try _contents()
        if _checkpoint {
            _saved = data
            edits = 0
        }
        return data
    }

    override func updateChangeCount(_ change: UIDocument.ChangeKind) {
        super.updateChangeCount(change)
        switch change {
        case .done, .redone: edits += 1
        case .undone: edits -= 1
        default: break
        }
    }

    func save(checkpoint: Bool, completionHandler: @escaping @Sendable (Bool) -> Void) {
        _checkpoint = checkpoint
        save(to: fileURL, for: .forOverwriting, completionHandler: completionHandler)
        _checkpoint = false
    }

    @MainActor
    func revertToSaved() {
        try? load(fromContents: _saved, ofType: nil)
        undoManager.removeAllActions()
        reader?.reload()
        super.updateChangeCount(.done)
    }

    override func revert(toContentsOf url: URL, completionHandler: ((Bool) -> Void)? = nil) {
        nonisolated(unsafe) let done = completionHandler
        nonisolated(unsafe) let doc = self
        super.revert(toContentsOf: url) { ok in
            if ok { Task { @MainActor in doc.reader?.reload() } }
            done?(ok)
        }
    }

    override func handleError(_ error: any Error, userInteractionPermitted: Bool) {
        failure = error
        super.handleError(error, userInteractionPermitted: userInteractionPermitted)
    }

    @MainActor
    static var paper: CGSize {
        (Locale.current.isUS ? PaperSize.letter : .a4).points ?? .zero
    }

    @MainActor
    static func open(untitled data: Data) {
        let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        guard let url = try? write(data, in: folder) else { return Platform.beep() }
        DocumentBrowser.open(url)
    }

    static func write(_ data: Data, in folder: URL) throws -> URL {
        let base = String(localized: "Untitled")
        var url = folder.appendingPathComponent(base).appendingPathExtension("pdf")
        var count = 1
        while FileManager.default.fileExists(atPath: url.path) {
            count += 1
            url = folder.appendingPathComponent(String(localized: "\(base) \(count)")).appendingPathExtension("pdf")
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: url)
        return url
    }
}
#endif
