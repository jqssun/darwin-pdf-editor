import AppKit
@testable import PDFEditor
import PDFKit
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
        SignaturePlacement.place(signature, type: .mine, at: CGPoint(x: 150, y: 150), page: 0, editor: editor)
        let placed = try XCTUnwrap(editor.document.page(at: 0)?.annotations.first)
        XCTAssertEqual(placed.bounds.height, 36, accuracy: 0.001)
        XCTAssertEqual(placed.bounds.midX, 150, accuracy: 0.001)
        XCTAssertEqual(placed.bounds.midY, 150, accuracy: 0.001)

        let data = try XCTUnwrap(editor.document.dataRepresentation())
        let raw = try XCTUnwrap(FormsFixture.object(in: data, containing: "/Subtype /Ink"))
        for key in ["/PDFEditorSignType 1", "/InkList [ [", "/BS << /W", "/F 4", "/AP"] {
            XCTAssertTrue(raw.contains(key), "\(key) missing in \(raw)")
        }
    }

    func testPlacementStaysInsideCropBox() throws {
        let page = try XCTUnwrap(PDFDocument(data: FormsFixture.blank())?.page(at: 0))
        let rect = SignaturePlacement.rect(for: ink(), at: CGPoint(x: 295, y: 2), on: page)
        XCTAssertTrue(page.bounds(for: .cropBox).contains(rect))
        XCTAssertEqual(rect.height, 36, accuracy: 0.001)
    }
}
