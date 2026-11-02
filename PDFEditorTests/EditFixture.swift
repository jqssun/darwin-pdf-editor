import AppKit
@testable import PDFEditor
import PDFKit
import XCTest

enum EditFixture {
    static func pdf(_ objects: [String]) -> Data {
        var data = Data("%PDF-1.7\n".utf8)
        var offsets: [Int] = []
        for (index, object) in objects.enumerated() {
            offsets.append(data.count)
            data.append(Data("\(index + 1) 0 obj\n\(object)\nendobj\n".utf8))
        }
        let start = data.count
        var table = "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for offset in offsets {
            table += String(format: "%010d 00000 n \n", offset)
        }
        table += "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(start)\n%%EOF\n"
        data.append(Data(table.utf8))
        return data
    }

    static var widths: String {
        let font = CTFontCreateWithName("Helvetica" as CFString, 1000, nil)
        let values = (32 ... 126).map { code -> String in
            var unit = UniChar(code)
            var glyph = CGGlyph()
            CTFontGetGlyphsForCharacters(font, &unit, &glyph, 1)
            var advance = CGSize.zero
            CTFontGetAdvancesForGlyphs(font, .horizontal, &glyph, &advance, 1)
            return String(Int(advance.width.rounded()))
        }
        return values.joined(separator: " ")
    }

    static func page(
        _ content: String,
        resources: String = "<< /Font << /F1 5 0 R >> >>",
        extra: [String] = [],
        page: String = "",
        font: String? = nil
    ) -> Data {
        pdf([
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 612 792] >>",
            "<< /Type /Page /Parent 2 0 R /Resources \(resources) /Contents 4 0 R \(page) >>",
            "<< /Length \(content.utf8.count) >>\nstream\n\(content)\nendstream",
            font ?? "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding /FirstChar 32 /LastChar 126 /Widths [\(widths)] >>"
        ] + extra)
    }

    static func quartz(size: CGSize = CGSize(width: 612, height: 792), draw: (CGContext) -> Void) -> Data {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: size)
        let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
        context.beginPDFPage(nil)
        draw(context)
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }

    static func text(_ string: String, at point: CGPoint, size: CGFloat = 24, font: String = "Helvetica") -> Data {
        quartz { context in
            let line = CTLineCreateWithAttributedString(NSAttributedString(
                string: string,
                attributes: [.font: NSFont(name: font, size: size)!]
            ))
            context.textPosition = point
            CTLineDraw(line, context)
        }
    }

    static func saved(_ content: PageContent) throws -> Data {
        try XCTUnwrap(content.store as? PDFStore).rewritten(.none)
    }
}
