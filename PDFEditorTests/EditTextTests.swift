import AppKit
@testable import PDFEditor
import PDFKit
import XCTest

final class EditTextTests: XCTestCase {
    private let body = "The quick brown fox jumps over the lazy dog and keeps running far away."

    private func page(alignment: NSTextAlignment = .left) -> Data {
        EditFixture.quartz { context in
            let style = NSMutableParagraphStyle()
            style.alignment = alignment
            let draw = { (text: String, size: CGFloat, rect: CGRect) in
                let string = NSAttributedString(
                    string: text,
                    attributes: [.font: NSFont(name: "Helvetica", size: size)!, .paragraphStyle: style]
                )
                let setter = CTFramesetterCreateWithAttributedString(string)
                CTFrameDraw(CTFramesetterCreateFrame(setter, CFRange(), CGPath(rect: rect, transform: nil), nil), context)
            }
            draw("Heading", 24, CGRect(x: 50, y: 680, width: 300, height: 40))
            draw(self.body, 12, CGRect(x: 50, y: 560, width: 160, height: 100))
            draw("Side note", 12, CGRect(x: 400, y: 560, width: 150, height: 100))
        }
    }

    func testParagraphLinesFormOneBlockAndColumnsStaySeparate() throws {
        let blocks = try ContentTextLayout.blocks(PageContent(data: page()).glyphs)

        XCTAssertEqual(blocks.count, 3)
        let paragraph = try XCTUnwrap(blocks.first { $0.lines.count > 1 })
        XCTAssertEqual(paragraph.lines.count, 3)
        XCTAssertEqual(paragraph.attributed().string, body)
        XCTAssertEqual(paragraph.alignment, .left)
        XCTAssertEqual(paragraph.frame.minX, 50, accuracy: 1.5)
        let font = try XCTUnwrap(paragraph.attributed().attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
        XCTAssertEqual(font.fontName, "Helvetica")
        XCTAssertEqual(font.pointSize, 12, accuracy: 0.05)
    }

    func testEditingParagraphReplacesItInPlace() throws {
        let content = try PageContent(data: page())
        let block = try XCTUnwrap(ContentTextLayout.blocks(content.glyphs).first { $0.lines.count > 1 })
        let text = NSMutableAttributedString(attributedString: block.attributed())
        text.replaceCharacters(in: NSRange(location: 4, length: 5), with: "slow")

        try ContentEditing.text(
            text,
            replacing: block,
            in: content,
            left: block.frame.minX,
            top: nil,
            width: block.frame.width + 2,
            angle: block.angle
        )

        let output = try EditFixture.saved(content)
        let after = try PageContent(data: output)
        let edited = try XCTUnwrap(ContentTextLayout.blocks(after.glyphs).first { $0.lines.count > 1 })
        XCTAssertEqual(edited.attributed().string, body.replacingOccurrences(of: "quick", with: "slow"))
        XCTAssertEqual(edited.lines[0].baseline, block.lines[0].baseline, accuracy: 0.5)
        XCTAssertEqual(edited.frame.minX, block.frame.minX, accuracy: 0.5)
        XCTAssertTrue(EditFixture.string(output).contains("Heading"))
        XCTAssertFalse(EditFixture.string(output).contains("quick"))
    }

    func testFontNamesResolveToInstalledFonts() {
        XCTAssertEqual(FontResolver.font(named: "AAAAAB+Helvetica-Bold", size: 12)?.fontName, "Helvetica-Bold")
        XCTAssertEqual(FontResolver.font(named: "Times-Roman", size: 12)?.fontName, "Times-Roman")
        XCTAssertEqual(FontResolver.font(named: "Tahoma,Bold", size: 12)?.fontName, "Helvetica-Bold")
        XCTAssertEqual(FontResolver.font(named: "NoSuchFont-BoldItalic", size: 12)?.fontName, "Helvetica-BoldOblique")
        XCTAssertNil(FontResolver.font(named: "NoSuchFont", size: 12, rollback: false))
    }
}
