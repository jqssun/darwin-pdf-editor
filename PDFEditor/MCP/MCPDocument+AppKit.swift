#if os(macOS)
import AppKit

extension MCPDocument {
    static var all: [MCPDocument] {
        NSDocumentController.shared.documents.compactMap { document in
            guard let file = document as? PDFFileDocument, let reader = _reader(of: file) else { return nil }
            return MCPDocument(file: file, reader: reader)
        }
    }

    var isEdited: Bool {
        file.isDocumentEdited
    }

    static func load(_ url: URL, password: String) async throws -> MCPDocument {
        let (document, alreadyOpen) = try await NSDocumentController.shared.openDocument(withContentsOf: url, display: false)
        guard let file = document as? PDFFileDocument else { throw MCPError("\(url.lastPathComponent) is not a PDF") }
        if !alreadyOpen {
            file.password = password
            file.makeWindowControllers()
            file.showWindows()
        }
        guard let reader = _reader(of: file) else { throw MCPError("\(url.lastPathComponent) did not open") }
        return MCPDocument(file: file, reader: reader)
    }

    func save() async throws {
        guard let url, let type = file.fileType else { throw MCPError("\(name) has no file yet, use saveDocumentAs") }
        try await file.save(to: url, ofType: type, for: .saveOperation)
    }

    func save(as url: URL) async throws -> MCPDocument {
        try await file.save(to: url, ofType: file.fileType ?? "PDF", for: .saveAsOperation)
        return self
    }

    func revert() throws {
        guard let url, let type = file.fileType else { throw MCPError("\(name) has no file to go back to") }
        try file.revert(toContentsOf: url, ofType: type)
    }

    func close() {
        file.close()
    }

    static func untitled() throws -> MCPDocument {
        let before = Set(NSDocumentController.shared.documents.map(ObjectIdentifier.init))
        (NSApp.delegate as? PDFEditorApp)?.open(untitled: PDFFileDocument.blank)
        guard let made = all.first(where: { !before.contains(ObjectIdentifier($0.file)) }) else { throw MCPError("the new document did not open") }
        return made
    }

    private static func _reader(of file: PDFFileDocument) -> ReaderController? {
        file.windowControllers.lazy.compactMap { $0 as? ReaderController }.first
    }
}
#endif
