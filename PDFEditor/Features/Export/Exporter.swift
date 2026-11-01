import AppKit
import ImageIO
import PDFKit

enum Exporter {
    static let pageBreak = "\r\n\r\n"
    static let dpi: CGFloat = 300
    static let jpegQuality = 0.99

    static func write(_ data: Data, as format: ExportFormat, to url: URL) throws {
        guard let document = PDFDocument(data: data) else { throw CocoaError(.fileReadCorruptFile) }
        if format.isImage {
            try _writeImages(of: document, as: format, to: url)
        } else {
            try text(of: document, as: format).write(to: url, options: .atomic)
        }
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

    static func pixelSize(of page: PDFPage) -> (width: Int, height: Int) {
        let size = page.displaySize
        return (Int((size.width * dpi / 72).rounded(.up)), Int((size.height * dpi / 72).rounded(.up)))
    }

    static func image(of page: PDFPage, as format: ExportFormat) throws -> Data {
        let (width, height) = pixelSize(of: page)
        let space = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: space,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else {
            throw CocoaError(.fileWriteUnknown)
        }
        context.setFillColor(.white)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: dpi / 72, y: dpi / 72)
        page.draw(with: .cropBox, to: context)
        guard let data = context.makeImage()?.data(as: format.type, quality: format == .jpg ? jpegQuality : nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return data
    }

    static func encrypted(_ data: Data, password: String) -> Data? {
        PDFDocument(data: data)?.dataRepresentation(options: [
            PDFDocumentWriteOption.ownerPasswordOption: password,
            PDFDocumentWriteOption.userPasswordOption: password
        ])
    }

    static func merged(_ documents: [PDFDocument]) -> Data? {
        let out = PDFDocument()
        for document in documents {
            for index in 0 ..< document.pageCount {
                guard let page = document.page(at: index)?.copy() as? PDFPage else { return nil }
                out.insert(page, at: out.pageCount)
            }
        }
        return out.fileData
    }

    static func mergedName(_ first: String) -> String {
        String(localized: "\(first) (Merged).\("pdf")")
    }

    private static func _writeImages(of document: PDFDocument, as format: ExportFormat, to url: URL) throws {
        if document.pageCount == 1, let page = document.page(at: 0) {
            try image(of: page, as: format).write(to: url, options: .atomic)
            return
        }
        let files = FileManager.default
        try? files.removeItem(at: url)
        try files.createDirectory(at: url, withIntermediateDirectories: true)
        for index in 0 ..< document.pageCount {
            guard let page = document.page(at: index) else { continue }
            let file = url.appendingPathComponent(String(localized: "page \(index + 1)")).appendingPathExtension(for: format.type)
            try autoreleasepool { try image(of: page, as: format).write(to: file) }
        }
    }
}
