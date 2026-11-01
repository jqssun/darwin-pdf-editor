import AppKit
@testable import PDFEditor
import PDFKit
import XCTest

@MainActor
final class FormsToolTests: XCTestCase {
    func testDatePresetsAreLocaleLongMediumShort() {
        let locale = Locale(identifier: "en_US")
        let expected = [DateFormatter.Style.long, .medium, .short].map { style in
            let formatter = DateFormatter()
            formatter.locale = locale
            formatter.dateStyle = style
            return formatter.dateFormat!
        }
        XCTAssertEqual(DatePresets.formats(locale: locale), expected)
        let date = Date(timeIntervalSince1970: 1_793_491_200)
        let short = DateFormatter()
        short.locale = locale
        short.dateStyle = .short
        XCTAssertEqual(DatePresets.string(date, format: expected[2], locale: locale), short.string(from: date))
    }

    func testFormTextIsBlackHelveticaFreeTextThatSurvivesSave() throws {
        let editor = try FormsFixture.editor(FormsFixture.blank())
        let page = try XCTUnwrap(editor.document.page(at: 0))
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "FormsToolTests"))
        defaults.removePersistentDomain(forName: "FormsToolTests")
        let tool = TextBoxTool(.formText, settings: AnnotateSettings(defaults: defaults))
        let rect = FreeTextLayout.fit("Jane Doe", font: .systemFont(ofSize: 12), topLeft: CGPoint(x: 20, y: 220), maxWidth: 200)
        let text = try XCTUnwrap(tool.commit("Jane Doe", rect: rect, on: page, existing: nil, editor: editor))
        XCTAssertEqual(text.textStyle.font.fontName, "Helvetica")
        XCTAssertEqual(text.textStyle.font.pointSize, 12)
        XCTAssertTrue(RGBA(text.textStyle.color).near(.black))
        XCTAssertNil(text.fill)

        let data = try XCTUnwrap(editor.document.dataRepresentation())
        let back = try XCTUnwrap(PDFDocument(data: data)?.page(at: 0)?.annotations.first)
        XCTAssertEqual(back.type, "FreeText")
        XCTAssertEqual(back.contents, "Jane Doe")
        XCTAssertTrue(try XCTUnwrap(FormsFixture.object(in: data, containing: "/Subtype /FreeText")).contains("/AP"))
    }

    func testMarkSnapsToDetectedBox() throws {
        let data = FormsFixture.blank { context in
            context.setLineWidth(1)
            context.stroke(CGRect(x: 100, y: 100, width: 20, height: 20))
        }
        let page = try XCTUnwrap(PDFDocument(data: data)?.page(at: 0))

        let rect = MarkTool.rect(around: CGPoint(x: 108, y: 112), on: page)
        XCTAssertEqual(rect.midX, 110, accuracy: 1.5)
        XCTAssertEqual(rect.midY, 110, accuracy: 1.5)
        XCTAssertEqual(rect.width, 21, accuracy: 2.5)
    }

    func testMarkFallsBackToFifteenPointsCentered() throws {
        let page = try XCTUnwrap(PDFDocument(data: FormsFixture.blank())?.page(at: 0))
        let rect = MarkTool.rect(around: CGPoint(x: 50.25, y: 60.75), on: page)
        XCTAssertEqual(rect, CGRect(x: 42.25, y: 53.25, width: 15, height: 15).integral.insetBy(dx: -0.5, dy: -0.5))
    }

    func testClickAddsMarkAndClickingItAgainRemovesIt() throws {
        let editor = try FormsFixture.editor(FormsFixture.blank())
        let page = try XCTUnwrap(editor.document.page(at: 0))
        let tool = MarkTool(.cross)

        tool.begin(FormsFixture.hit(page, CGPoint(x: 50, y: 50)), editor: editor)
        XCTAssertEqual(page.annotations.count, 1)
        tool.begin(FormsFixture.hit(page, CGPoint(x: 52, y: 48)), editor: editor)
        XCTAssertTrue(page.annotations.isEmpty)
        editor.undoManager.undo()
        XCTAssertEqual(page.annotations.count, 1)
    }

    func testMarkSerializationRoundTripsIdentity() throws {
        let editor = try FormsFixture.editor(FormsFixture.blank())
        let page = try XCTUnwrap(editor.document.page(at: 0))
        MarkTool(.checkmark).begin(FormsFixture.hit(page, CGPoint(x: 50, y: 50)), editor: editor)

        let data = try XCTUnwrap(editor.document.dataRepresentation())
        let raw = try XCTUnwrap(FormsFixture.object(in: data, containing: "/Subtype /Stamp"))
        XCTAssertTrue(raw.contains("/Name /Checkmark"), raw)
        XCTAssertTrue(raw.contains("/AP"), raw)
        let back = try XCTUnwrap(PDFDocument(data: data)?.page(at: 0))
        XCTAssertNotNil(MarkTool.mark(at: CGPoint(x: 50, y: 50), on: back))
    }

    func testImageStampBakesImageIntoAppearance() throws {
        let editor = try FormsFixture.editor(FormsFixture.blank())
        try ImageTool.place(_image(width: 400, height: 100), at: CGPoint(x: 150, y: 150), page: 0, editor: editor)
        let stamp = try XCTUnwrap(editor.document.page(at: 0)?.annotations.first)
        XCTAssertEqual(stamp.bounds.width, 150, accuracy: 0.01)
        XCTAssertEqual(stamp.bounds.midX, 150, accuracy: 0.01)

        let data = try XCTUnwrap(editor.document.dataRepresentation())
        XCTAssertNotNil(FormsFixture.object(in: data, containing: "/Subtype /Image"))
        XCTAssertTrue(try XCTUnwrap(FormsFixture.object(in: data, containing: "/Subtype /Stamp")).contains("/AP"))
    }

    private func _image(width: Int, height: Int) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(context.makeImage())
    }
}
