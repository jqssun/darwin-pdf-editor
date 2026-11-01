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
        page: String = ""
    ) -> Data {
        pdf([
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 612 792] >>",
            "<< /Type /Page /Parent 2 0 R /Resources \(resources) /Contents 4 0 R \(page) >>",
            "<< /Length \(content.utf8.count) >>\nstream\n\(content)\nendstream",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding /FirstChar 32 /LastChar 126 /Widths [\(widths)] >>"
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

    static func string(_ data: Data) -> String {
        PDFDocument(data: data)?.page(at: 0)?.string ?? ""
    }

    static func contents(_ data: Data) throws -> String {
        let content = try PageContent(data: data)
        return try String(decoding: XCTUnwrap(content.streams[[]]).data, as: UTF8.self)
    }
}

final class EditEngineTests: XCTestCase {
    func testLexerKeepsOperatorRangesAndDecodesStrings() throws {
        let source = "BT /F1 12 Tf (a\\)b\\101) Tj [<0041> -20 (c)] TJ ET % note\n/Tag <</ActualText (x)>> BDC EMC"
        let ops = try ContentStream.ops(Data(source.utf8))

        XCTAssertEqual(ops.map(\.name), ["BT", "Tf", "Tj", "TJ", "ET", "BDC", "EMC"])
        XCTAssertEqual(ops[2].operands, [.string(Data("a)bA".utf8))])
        XCTAssertEqual(ops[3].operands, [.array([.string(Data([0, 0x41])), .int(-20), .string(Data("c".utf8))])])
        let bytes = Array(source.utf8)
        XCTAssertEqual(String(decoding: bytes[ops[1].range], as: UTF8.self), "/F1 12 Tf")
        XCTAssertEqual(String(decoding: bytes[ops[3].range], as: UTF8.self), "[<0041> -20 (c)] TJ")
        XCTAssertEqual(ops[5].operands.last?["ActualText"], .string(Data("x".utf8)))
    }

    func testInlineImageIsSingleOperation() throws {
        let source = "q BI /W 2 /H 1 /BPC 8 /CS /G ID \u{1}EI\u{2} EI Q"
        let ops = try ContentStream.ops(Data(source.utf8))

        XCTAssertEqual(ops.map(\.name), ["q", "BI", "Q"])
        XCTAssertEqual(ops[1].operands.first?["W"], .int(2))
    }

    func testReaderInheritsPageAttributesAndJoinsContentArrays() throws {
        let data = EditFixture.pdf([
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 300 400] /Rotate 90 >>",
            "<< /Type /Page /Parent 2 0 R /Contents [4 0 R 5 0 R] /Resources << >> >>",
            "<< /Length 10 >>\nstream\n0 0 m 10 \nendstream",
            "<< /Length 7 >>\nstream\n10 l S\nendstream"
        ])
        let content = try PageContent(data: data)

        XCTAssertEqual(content.mediaBox, CGRect(x: 0, y: 0, width: 300, height: 400))
        XCTAssertEqual(content.rotation, 90)
        XCTAssertEqual(content.streams[[]]?.ops.map(\.name), ["m", "l", "S"])
        XCTAssertEqual(content.paints.first?.bounds, CGRect(x: 0, y: 0, width: 10, height: 10).insetBy(dx: -0.5, dy: -0.5))
    }

    func testFlateRoundTripReadsQuartzStreams() throws {
        let text = Data(String(repeating: "BT (hello) Tj ET\n", count: 50).utf8)
        XCTAssertEqual(try PDFFileReader.inflate(PDFFileReader.deflate(text)), text)

        let content = try PageContent(data: EditFixture.quartz { $0.fill(CGRect(x: 10, y: 20, width: 30, height: 40)) })
        XCTAssertEqual(content.paints.map(\.bounds), [CGRect(x: 10, y: 20, width: 30, height: 40)])
    }

    func testGlyphGeometryFollowsTextMatrix() throws {
        let content = try PageContent(data: EditFixture.page("BT /F1 20 Tf 100 700 Td 2 Tc (AV) Tj ET"))
        let glyphs = content.glyphs

        XCTAssertEqual(glyphs.map(\.text), ["A", "V"])
        XCTAssertEqual(glyphs[0].origin.x, 100, accuracy: 0.01)
        XCTAssertEqual(glyphs[1].origin.x, 100 + 20 * 0.667 + 2, accuracy: 0.01)
        XCTAssertEqual(glyphs[0].size, 20, accuracy: 0.01)
        XCTAssertEqual(glyphs[0].angle, 0, accuracy: 0.001)
    }

    func testRemovingGlyphKeepsRemainingGlyphsInPlace() throws {
        let data = EditFixture.page("BT /F1 20 Tf 100 700 Td 1 Tc 3 Tw (secret word) Tj ET")
        let content = try PageContent(data: data)
        var builder = PageBuilder(content)
        builder.remove(Array(content.glyphs[2 ..< 4]))

        let output = try builder.build()
        let after = try PageContent(data: output)

        XCTAssertEqual(after.glyphs.map(\.text).joined(), "seet word")
        let before = content.glyphs.enumerated().filter { !(2 ..< 4).contains($0.offset) }.map(\.element.origin.x)
        for (old, new) in zip(before, after.glyphs.map(\.origin.x)) {
            XCTAssertEqual(old, new, accuracy: 0.01)
        }
        XCTAssertEqual(EditFixture.string(output).replacingOccurrences(of: " ", with: ""), "seetword")
    }

    func testRemovingGlyphsInsideFormCopiesTheForm() throws {
        let form = "BT /F1 10 Tf 0 0 Td (inside) Tj ET"
        let data = EditFixture.page(
            "q 1 0 0 1 50 50 cm /Fm1 Do Q q 1 0 0 1 300 300 cm /Fm1 Do Q",
            resources: "<< /XObject << /Fm1 6 0 R >> >>",
            extra: [
                "<< /Type /XObject /Subtype /Form /BBox [0 0 100 100] /Resources << /Font << /F1 5 0 R >> >> /Length \(form.utf8.count) >>\nstream\n\(form)\nendstream"
            ]
        )
        let content = try PageContent(data: data)
        XCTAssertEqual(content.glyphs.count, 12)
        var builder = PageBuilder(content)
        builder.remove(content.glyphs.filter { $0.origin.x < 200 })

        let after = try PageContent(data: builder.build())

        XCTAssertEqual(after.glyphs.map(\.text).joined(), "inside")
        XCTAssertEqual(after.glyphs.first?.origin.x ?? 0, 300, accuracy: 0.01)
    }

    func testQuotesAreExpandedWhenTrimmed() throws {
        let data = EditFixture.page("BT /F1 10 Tf 14 TL 100 700 Td (one) Tj 2 1 (two) \" ET")
        let content = try PageContent(data: data)
        var builder = PageBuilder(content)
        builder.remove(content.glyphs.filter { $0.text == "w" })

        let after = try PageContent(data: builder.build())

        XCTAssertEqual(after.glyphs.map(\.text).joined(), "oneto")
        XCTAssertEqual(after.glyphs.last?.origin.y ?? 0, 686, accuracy: 0.01)
        XCTAssertEqual(after.glyphs.last?.origin.x ?? 0, content.glyphs.last?.origin.x ?? 0, accuracy: 0.01)
    }

    func testCoreTextOutputDecodesTypeZeroAndActualText() throws {
        let data = EditFixture.quartz { context in
            let string = NSAttributedString(string: "fi Привет 漢字", attributes: [.font: NSFont(name: "Helvetica", size: 20)!])
            context.textPosition = CGPoint(x: 50, y: 500)
            CTLineDraw(CTLineCreateWithAttributedString(string), context)
        }
        let content = try PageContent(data: data)

        XCTAssertEqual(content.glyphs.map(\.text).joined(), "fi Привет 漢字")
        XCTAssertTrue(content.glyphs.allSatisfy { abs($0.origin.y - 500) < 0.01 })
    }

    func testGlyphNamesMapToUnicode() {
        XCTAssertEqual(GlyphNames.unicode("eacute"), "é")
        XCTAssertEqual(GlyphNames.unicode("Euro"), "€")
        XCTAssertEqual(GlyphNames.unicode("ydieresis"), "ÿ")
        XCTAssertEqual(GlyphNames.unicode("bracketleft"), "[")
        XCTAssertEqual(GlyphNames.unicode("uni0041"), "A")
        XCTAssertEqual(GlyphNames.unicode("f_f"), "ff")
        XCTAssertEqual(GlyphNames.unicode("a.sc"), "a")
    }

    func testBezierBoundsUseCurveExtremes() {
        let points = PageContent.curveExtremes(from: .zero, CGPoint(x: 0, y: 100), CGPoint(x: 100, y: 100), CGPoint(x: 100, y: 0))
        let top = points.map(\.y).max() ?? 0
        XCTAssertEqual(top, 75, accuracy: 0.01)
    }
}
