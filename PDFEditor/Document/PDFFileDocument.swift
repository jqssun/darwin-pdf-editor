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
        pdf = SourcedDocument(data: data) ?? PDFDocument()
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents, let pdf = SourcedDocument(data: data) else {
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

/// keeps opened bytes
final class SourcedDocument: PDFDocument {
    let source: Data
    let signed: SignedState
    var password = ""

    override init?(data: Data) {
        source = data
        signed = SignedState(data)
        super.init(data: data)
    }
}

extension PDFDocument {
    /// what goes to disk
    var fileData: Data? {
        let sourced = self as? SourcedDocument
        let encrypted = sourced?.isEncrypted == true
        let written = encrypted
            ? dataRepresentation(options: [PDFDocumentWriteOption.userPasswordOption: "", PDFDocumentWriteOption.ownerPasswordOption: ""])
            : dataRepresentation()
        return written.map { data in
            var out = XFAForm.synced(FieldRepair.repaired(
                LinkRepair.repaired(data),
                source: sourced?.source,
                password: sourced?.password ?? ""
            ))
            if encrypted, let sourced { out = Encryption.restored(out, source: sourced.source, password: sourced.password) }
            return sourced?.signed.saved(out, for: self) ?? out
        }
    }

    var signatures: SignedState? {
        (self as? SourcedDocument)?.signed
    }
}
