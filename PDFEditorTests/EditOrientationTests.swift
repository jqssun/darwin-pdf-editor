import AppKit
@testable import PDFEditor
import PDFKit
import XCTest

extension EditFixture {
    static func vertical(_ content: String, encoding: String = "/Identity-V", extra: [String] = []) -> Data {
        let map = """
        /CIDInit /ProcSet findresource begin 12 dict begin begincmap 1 begincodespacerange <0000> <FFFF> endcodespacerange
        3 beginbfchar <094E> <7E26> <097B> <66F8> <0356> <304D> endbfchar endcmap end end
        """
        return page(
            content,
            extra: [
                "<< /Type /Font /Subtype /CIDFontType0 /BaseFont /HiraMinProN-W3 /DW 1000 /W2 [2427 [-500 500 880]] "
                    + "/CIDSystemInfo << /Registry (Adobe) /Ordering (Japan1) /Supplement 4 >> >>",
                "<< /Length \(map.utf8.count) >>\nstream\n\(map)\nendstream"
            ] + extra,
            font: "<< /Type /Font /Subtype /Type0 /BaseFont /HiraMinProN-W3 /Encoding \(encoding) /DescendantFonts [6 0 R] /ToUnicode 7 0 R >>"
        )
    }

    static func turned(_ lines: [String], by angle: CGFloat, shear: CGFloat = 0) -> Data {
        quartz { context in
            context.translateBy(x: 150, y: 300)
            context.rotate(by: angle)
            context.concatenate(CGAffineTransform(a: 1, b: 0, c: shear, d: 1, tx: 0, ty: 0))
            for (index, text) in lines.enumerated() {
                context.textPosition = CGPoint(x: 0, y: -CGFloat(index) * 16)
                CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(
                    string: text,
                    attributes: [.font: NSFont(name: "Helvetica", size: 12)!]
                )), context)
            }
        }
    }
}

final class EditOrientationTests: XCTestCase {
    private func replace(_ block: ContentTextBlock, in content: PageContent, with string: String) throws -> PageContent {
        let text = NSMutableAttributedString(attributedString: block.attributed())
        text.replaceCharacters(in: NSRange(location: 0, length: text.length), with: string)
        try ContentEditing.text(
            text,
            replacing: block,
            in: content,
            left: block.frame.minX,
            top: nil,
            width: block.frame.width + 2,
            angle: block.angle
        )
        return try PageContent(data: EditFixture.saved(content))
    }

    func testTextAtAnyAngleFormsBlockAndKeepsItsAngle() throws {
        let angle = CGFloat.pi / 6
        let content = try PageContent(data: EditFixture.turned(["Turned text line", "and another one"], by: angle))
        let block = try XCTUnwrap(ContentTextLayout.blocks(content.glyphs).first)
        XCTAssertEqual(block.angle, angle, accuracy: 0.001)
        XCTAssertEqual(block.lines.count, 2)
        XCTAssertEqual(block.attributed().string, "Turned text line and another one")
        XCTAssertTrue(block.contains(CGPoint(x: 150 + 30 * cos(angle), y: 303 + 30 * sin(angle))))

        let after = try replace(block, in: content, with: "Edited")

        XCTAssertEqual(after.glyphs.map(\.text).joined(), "Edited")
        XCTAssertTrue(after.glyphs.allSatisfy { abs($0.angle - angle) < 0.001 })
        XCTAssertEqual(after.glyphs[0].origin.x, content.glyphs[0].origin.x, accuracy: 0.5)
        XCTAssertEqual(after.glyphs[0].origin.y, content.glyphs[0].origin.y, accuracy: 0.5)
    }

    func testNearRightAngleSnapsToIt() throws {
        let content = try PageContent(data: EditFixture.turned(["Almost level"], by: 0.5 * .pi / 180))
        XCTAssertEqual(ContentTextLayout.blocks(content.glyphs).first?.angle, 0)
    }

    func testIdentityVGlyphsRunDownTheColumn() throws {
        let content = try PageContent(data: EditFixture.vertical("BT /F1 20 Tf 1 0 0 1 300 700 Tm [<094E> 500 <097B> <0356>] TJ ET"))
        let glyphs = content.glyphs

        XCTAssertEqual(glyphs.map(\.text).joined(), "縦書き")
        XCTAssertTrue(glyphs.allSatisfy(\.vertical))
        for (glyph, top) in zip(glyphs, [700.0, 670, 660]) {
            XCTAssertEqual(glyph.origin.x, 300, accuracy: 0.001)
            XCTAssertEqual(glyph.origin.y, top, accuracy: 0.001)
            XCTAssertEqual(glyph.bounds.minX, 290, accuracy: 0.001)
            XCTAssertEqual(glyph.bounds.maxY, top, accuracy: 0.001)
            XCTAssertEqual(glyph.flow, -.pi / 2, accuracy: 0.001)
        }
        XCTAssertEqual(glyphs.map { ($0.bounds.height * 1000).rounded() / 1000 }, [20, 10, 20])
    }
}
