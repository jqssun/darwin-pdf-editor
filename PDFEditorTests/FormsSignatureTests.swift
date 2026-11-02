import AppKit
@testable import PDFEditor
import XCTest

@MainActor
final class FormsSignatureTests: XCTestCase {
    private func ink() -> InkSignature {
        InkSignature(strokes: [
            [InkPoint(x: 10, y: 10, width: 1.2), InkPoint(x: 40, y: 30, width: 1.8), InkPoint(x: 70, y: 12, width: 1.0)],
            [InkPoint(x: 20, y: 40, width: 1.5), InkPoint(x: 60, y: 40, width: 1.5)]
        ], color: .black)!
    }

    func testInkSignatureIsCroppedToInk() throws {
        let signature = ink()
        let points = signature.paths.flatMap(\.self)
        XCTAssertEqual(try XCTUnwrap(points.map(\.x).min()), 1.9, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(points.map(\.y).min()), 1.9, accuracy: 0.001)
        XCTAssertEqual(signature.size.width, 63.8, accuracy: 0.001)
        XCTAssertEqual(signature.size.height, 33.8, accuracy: 0.001)
    }

    func testInkPlacementCentersAtPDFScale() throws {
        let editor = try FormsFixture.editor(FormsFixture.blank())
        let signature = ink()
        SignaturePlacement.place(signature, at: CGPoint(x: 150, y: 150), page: 0, editor: editor)
        let placed = try XCTUnwrap(editor.doc.page(at: 0)?.annots.first)
        XCTAssertEqual(placed.rect.height, 36, accuracy: 0.001)
        XCTAssertEqual(placed.rect.midX, 150, accuracy: 0.001)
        XCTAssertEqual(placed.rect.midY, 150, accuracy: 0.001)

        let back = try XCTUnwrap(Doc(data: editor.doc.saved()).page(at: 0)?.annots.first)
        XCTAssertEqual(back.subtype, "Stamp")
        XCTAssertTrue(back.isSignature)
        XCTAssertTrue(back.flags.contains(.print))
        XCTAssertNotNil(back.appearance)
    }

    func testPlacementStaysInsideCropBox() throws {
        let page = try XCTUnwrap(Doc(data: FormsFixture.blank()).page(at: 0))
        let rect = SignaturePlacement.rect(for: ink(), at: CGPoint(x: 295, y: 2), on: page)
        XCTAssertTrue(page.cropBox.contains(rect))
        XCTAssertEqual(rect.height, 36, accuracy: 0.001)
    }
}
