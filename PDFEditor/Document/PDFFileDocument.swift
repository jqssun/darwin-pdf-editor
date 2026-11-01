import PDFKit
import SwiftUI
import UniformTypeIdentifiers

final class PDFFileDocument: ReferenceFileDocument, @unchecked Sendable {
    static let readableContentTypes: [UTType] = [.pdf]

    let data: Data
    let pdf: PDFDocument

    convenience init() {
        let size = Locale.current.measurementSystem == .us ? CGSize(width: 612, height: 792) : CGSize(width: 595, height: 842)
        let blank = NSMutableData()
        var box = CGRect(origin: .zero, size: size)
        if let consumer = CGDataConsumer(data: blank), let context = CGContext(consumer: consumer, mediaBox: &box, nil) {
            context.beginPDFPage(nil)
            context.endPDFPage()
            context.closePDF()
        }
        self.init(data: blank as Data)
    }

    init(data: Data) {
        self.data = data
        pdf = PDFDocument(data: data) ?? PDFDocument()
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents, let pdf = PDFDocument(data: data) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.data = data
        self.pdf = pdf
    }

    func snapshot(contentType: UTType) throws -> Data {
        guard let data = pdf.fileData else { throw CocoaError(.fileWriteUnknown) }
        return data
    }

    func fileWrapper(snapshot: Data, configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: snapshot)
    }
}

extension PDFDocument {
    /// what goes to disk
    var fileData: Data? {
        dataRepresentation().map(LinkRepair.repaired)
    }
}
