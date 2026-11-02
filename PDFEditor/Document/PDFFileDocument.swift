import SwiftUI
import UniformTypeIdentifiers

final class PDFFileDocument: ReferenceFileDocument, @unchecked Sendable {
    static let readableContentTypes: [UTType] = [.pdf]

    let data: Data
    var doc: Doc?

    convenience init() {
        self.init(data: PDFCanvas.page(CGRect(origin: .zero, size: NSPrintInfo.shared.paperSize)) { _ in } ?? Data())
    }

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        do {
            _ = try PDFFileReader(data: data)
        } catch is PDFFileReader.Locked {
        } catch {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.data = data
    }

    func snapshot(contentType: UTType) throws -> Data {
        guard let doc else { return data }
        return Thread.isMainThread ? try doc.saved() : try DispatchQueue.main.sync { try doc.saved() }
    }

    func fileWrapper(snapshot: Data, configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: snapshot)
    }
}
