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

    func testCenteredParagraphIsDetected() throws {
        let blocks = try ContentTextLayout.blocks(PageContent(data: page(alignment: .center)).glyphs)
        XCTAssertEqual(blocks.first { $0.lines.count > 1 }?.alignment, .center)
    }

    func testEditingParagraphReplacesItInPlace() throws {
        let content = try PageContent(data: page())
        let block = try XCTUnwrap(ContentTextLayout.blocks(content.glyphs).first { $0.lines.count > 1 })
        let text = NSMutableAttributedString(attributedString: block.attributed())
        text.replaceCharacters(in: NSRange(location: 4, length: 5), with: "slow")

        let output = try ContentEditing.text(
            text,
            replacing: block,
            in: content,
            left: block.frame.minX,
            top: nil,
            width: block.frame.width + 2,
            angle: block.angle
        )

        let after = try PageContent(data: output)
        let edited = try XCTUnwrap(ContentTextLayout.blocks(after.glyphs).first { $0.lines.count > 1 })
        XCTAssertEqual(edited.attributed().string, body.replacingOccurrences(of: "quick", with: "slow"))
        XCTAssertEqual(edited.lines[0].baseline, block.lines[0].baseline, accuracy: 0.5)
        XCTAssertEqual(edited.frame.minX, block.frame.minX, accuracy: 0.5)
        XCTAssertTrue(EditFixture.string(output).contains("Heading"))
        XCTAssertFalse(EditFixture.string(output).contains("quick"))
    }

    @MainActor
    func testAddedTextIsPageContentAtTheClickedPoint() throws {
        let content = try PageContent(data: EditFixture.quartz { _ in })
        let text = try NSAttributedString(
            string: "Added",
            attributes: [.font: XCTUnwrap(NSFont(name: "Helvetica", size: 20)), .foregroundColor: NSColor.red]
        )

        let output = try ContentEditing.text(text, replacing: nil, in: content, left: 100, top: 500, width: nil, angle: 0)

        let after = try PageContent(data: output)
        XCTAssertEqual(after.glyphs.map(\.text).joined(), "Added")
        XCTAssertEqual(after.glyphs[0].bounds.minX, 100, accuracy: 2)
        let view = NSTextView(usingTextLayoutManager: false)
        view.textContainer?.lineFragmentPadding = 0
        view.textStorage?.setAttributedString(text)
        let manager = try XCTUnwrap(view.layoutManager)
        try manager.ensureLayout(for: XCTUnwrap(view.textContainer))
        let offset = manager.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil).minY + manager.location(forGlyphAt: 0).y
        XCTAssertEqual(after.glyphs[0].origin.y, 500 - offset, accuracy: 0.5)
        XCTAssertEqual(after.glyphs[0].color.components?.prefix(3).map { ($0 * 100).rounded() }, [100, 0, 0])
        XCTAssertTrue(PDFDocument(data: output)?.page(at: 0)?.annotations.isEmpty ?? false)
    }

    func testDeletingAllTextRemovesBlock() throws {
        let content = try PageContent(data: page())
        let block = try XCTUnwrap(ContentTextLayout.blocks(content.glyphs).first { $0.attributed().string == "Side note" })

        let output = try ContentEditing.text(NSAttributedString(), replacing: block, in: content, left: 0, top: nil, width: nil, angle: 0)

        XCTAssertFalse(EditFixture.string(output).contains("Side"))
    }

    func testRotatedTextKeepsItsAngle() throws {
        let data = EditFixture.quartz { context in
            context.translateBy(x: 300, y: 100)
            context.rotate(by: .pi / 2)
            context.textPosition = .zero
            CTLineDraw(
                CTLineCreateWithAttributedString(NSAttributedString(
                    string: "Up",
                    attributes: [.font: NSFont(name: "Helvetica", size: 20)!]
                )),
                context
            )
        }
        let content = try PageContent(data: data)
        let block = try XCTUnwrap(ContentTextLayout.blocks(content.glyphs).first)
        XCTAssertEqual(block.angle, .pi / 2, accuracy: 0.001)
        XCTAssertTrue(block.contains(CGPoint(x: 295, y: 110)))

        let output = try ContentEditing.text(
            NSAttributedString(string: "Down", attributes: [.font: XCTUnwrap(NSFont(name: "Helvetica", size: 20))]),
            replacing: block,
            in: content,
            left: block.frame.minX,
            top: nil,
            width: nil,
            angle: block.angle
        )

        let after = try PageContent(data: output)
        XCTAssertEqual(after.glyphs.map(\.text).joined(), "Down")
        XCTAssertEqual(after.glyphs[0].angle, .pi / 2, accuracy: 0.001)
        XCTAssertEqual(after.glyphs[0].origin.x, 300, accuracy: 0.5)
        XCTAssertEqual(after.glyphs[0].origin.y, 100, accuracy: 0.5)
    }

    func testFontNamesResolveToInstalledFonts() {
        XCTAssertEqual(FontResolver.font(named: "AAAAAB+Helvetica-Bold", size: 12)?.fontName, "Helvetica-Bold")
        XCTAssertEqual(FontResolver.font(named: "Times-Roman", size: 12)?.fontName, "Times-Roman")
        XCTAssertEqual(FontResolver.font(named: "Tahoma,Bold", size: 12)?.fontName, "Helvetica-Bold")
        XCTAssertEqual(FontResolver.font(named: "NoSuchFont-BoldItalic", size: 12)?.fontName, "Helvetica-BoldOblique")
        XCTAssertNil(FontResolver.font(named: "NoSuchFont", size: 12, rollback: false))
    }
}
