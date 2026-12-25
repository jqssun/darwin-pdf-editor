#if os(iOS)
import UIKit

extension MCPDocument {
    static var all: [MCPDocument] {
        SceneDelegate.all.compactMap(\.browser.reader).map { MCPDocument(file: $0.document, reader: $0) }
    }

    var isEdited: Bool {
        file.hasUnsavedChanges
    }

    static func load(_ url: URL, password: String = "") async throws -> MCPDocument {
        guard let browser = SceneDelegate.all.first?.browser else { throw MCPError("\(PDFEditorApp.name) has no window") }
        browser.open(url, password: password)
        for _ in 0 ..< 100 {
            if let shown = all.first(where: { $0.url.map(standard) == url }) { return shown }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        throw MCPError("\(url.lastPathComponent) did not open")
    }

    func save(as url: URL) async throws -> MCPDocument {
        try file._contents().write(to: url, options: .atomic)
        reader.close()
        return try await Self.load(url, password: file.doc?.password ?? "")
    }

    func revert() throws {
        file.revertToSaved()
    }

    func close() {
        reader.close()
    }

    static func untitled() async throws -> MCPDocument {
        let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return try await load(standard(PDFFileDocument.write(PDFFileDocument.blank, in: folder)))
    }

    func save() async throws {
        let file = file
        let saved = await withCheckedContinuation { done in file.save(checkpoint: true) { done.resume(returning: $0) } }
        if !saved { throw MCPError(file.failure?.localizedDescription ?? "\(name) could not be saved") }
    }
}
#endif
