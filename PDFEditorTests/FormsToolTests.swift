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

    func testMarkFallsBackToFifteenPointsCentered() throws {
        let page = try XCTUnwrap(PDFDocument(data: FormsFixture.blank())?.page(at: 0))
        let rect = MarkTool.rect(around: CGPoint(x: 50.25, y: 60.75), on: page)
        XCTAssertEqual(rect, CGRect(x: 42.25, y: 53.25, width: 15, height: 15).integral.insetBy(dx: -0.5, dy: -0.5))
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
}
