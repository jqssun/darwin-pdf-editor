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
        do {
            doc = try Doc(data: data)
        } catch is PDFFileReader.Locked {
            doc = nil
        } catch {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.data = data
    }

    override func canAsynchronouslyWrite(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType) -> Bool {
        true
    }

    override nonisolated func data(ofType typeName: String) throws -> Data {
        guard let doc else { return data ?? Data() }
        return try doc.saved()
    }

    override func makeWindowControllers() {
        if data == nil {
            data = PDFCanvas.page(CGRect(origin: .zero, size: NSPrintInfo.shared.paperSize)) { _ in } ?? Data()
        }
        addWindowController(ReaderWindowController(document: self))
    }

    override func revert(toContentsOf url: URL, ofType typeName: String) throws {
        try super.revert(toContentsOf: url, ofType: typeName)
        windowControllers.compactMap { $0 as? ReaderWindowController }.forEach { $0.reload() }
    }
}
