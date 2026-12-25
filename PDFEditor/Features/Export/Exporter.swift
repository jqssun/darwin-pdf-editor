import PDFKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

enum Exporter {
    static let pageBreak = "\r\n\r\n"
    static let dpi: CGFloat = 300
    static let jpegQuality = 0.99

    static func write(_ data: Data, password: String = "", as format: ExportFormat, to url: URL) throws {
        guard let document = PDFDocument(data: data) else { throw CocoaError(.fileReadCorruptFile) }
        document.unlock(withPassword: password)
        try text(of: document, as: format).write(to: url, options: .atomic)
    }

    static func text(of document: PDFDocument, as format: ExportFormat) throws -> Data {
        let pages = (0 ..< document.pageCount).compactMap(document.page(at:))
        guard pages.contains(where: { $0.string?.contains { !$0.isWhitespace } == true }) else { throw ExportError.noText }
        guard let type = format.documentType else {
            return Data(pages.map { ($0.string ?? "") + pageBreak }.joined().utf8)
        }
        let text = NSMutableAttributedString()
        for page in pages {
            if let content = page.attributedString { text.append(content) }
            text.append(NSAttributedString(string: pageBreak))
        }
        return try text.data(
            from: NSRange(location: 0, length: text.length),
            documentAttributes: [.documentType: type, .characterEncoding: String.Encoding.utf8.rawValue]
        )
    }

    @MainActor
    static func copy(of editor: DocumentEditor) throws -> Doc {
        let doc = editor.doc
        guard !editor.formFiller.signing.isPending else { throw ExportError.pendingSignature }
        guard let copy = try? Doc(data: doc.store.saved(), password: doc.password) else { throw CocoaError(.fileReadCorruptFile) }
        doc.preparers.forEach { $0(copy) }
        return copy
    }

    @MainActor
    static func image(of page: Page, with drawing: PageDrawing, as format: ExportFormat, dpi: CGFloat = dpi) throws -> Data {
        guard let data = drawing.image(page, scale: dpi / 72)?.data(as: format.type, quality: format == .jpg ? jpegQuality : nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return data
    }

    @MainActor
    static func writeImages(_ drawing: PageDrawing, as format: ExportFormat, to url: URL) async throws {
        let pages = drawing.doc.pages
        if pages.count == 1 {
            try image(of: pages[0], with: drawing, as: format).write(to: url, options: .atomic)
            return
        }
        let files = FileManager.default
        try? files.removeItem(at: url)
        try files.createDirectory(at: url, withIntermediateDirectories: true)
        for (index, page) in pages.enumerated() {
            let file = url.appendingPathComponent(String(localized: "page \(index + 1)")).appendingPathExtension(for: format.type)
            try autoreleasepool { try image(of: page, with: drawing, as: format).write(to: file) }
            await Task.yield()
        }
    }

    static func protected(_ data: Data, _ protection: PDFStore.Protection, current: String = "") throws -> Data {
        try PDFStore(data: data, password: current).rewritten(protection)
    }

    static func merged(_ sources: [(data: Data, password: String)]) throws -> Data {
        let store = PDFStore.blank()
        let out = Doc(store: store)
        for source in sources {
            let doc = try Doc(data: source.data, password: source.password)
            let version = doc.store.reader?.version ?? "1.7"
            if store.version.map({ $0.compare(version, options: .numeric) == .orderedAscending }) ?? true { store.version = version }
            out.adopt(doc, at: out.pageCount)
        }
        return store.rewritten(.none)
    }

    static func mergedName(_ first: String) -> String {
        String(localized: "\(first) (Merged).\("pdf")")
    }
}
