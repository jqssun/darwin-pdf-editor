#if os(macOS)
import AppKit

final class PDFFileDocument: NSDocument {
    nonisolated(unsafe) var data: Data?
    nonisolated(unsafe) var doc: Doc?

    override nonisolated init() {
        super.init()
    }

    override nonisolated static var autosavesInPlace: Bool {
        true
    }

    override static func canConcurrentlyReadDocuments(ofType typeName: String) -> Bool {
        true
    }

    override nonisolated func read(from data: Data, ofType typeName: String) throws {
        try _load(data)
    }

    override func canAsynchronouslyWrite(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType) -> Bool {
        true
    }

    override nonisolated func data(ofType typeName: String) throws -> Data {
        try _contents()
    }

    override func makeWindowControllers() {
        if data == nil { data = Self.blank }
        addWindowController(ReaderController(document: self))
    }

    override func revert(toContentsOf url: URL, ofType typeName: String) throws {
        try super.revert(toContentsOf: url, ofType: typeName)
        windowControllers.compactMap { $0 as? ReaderController }.forEach { $0.reload() }
    }

    static var paper: CGSize {
        NSPrintInfo.shared.paperSize
    }

    static func open(untitled data: Data) {
        let controller = NSDocumentController.shared
        guard let type = controller.defaultType,
              let document = try? controller.makeUntitledDocument(ofType: type) as? PDFFileDocument else { return }
        document.data = data
        controller.addDocument(document)
        document.makeWindowControllers()
        document.showWindows()
    }
}
#endif
