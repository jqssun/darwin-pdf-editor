import AppKit
@testable import PDFEditor
import XCTest

@MainActor
enum ObjectsFixture {
    static func halves(width: Int = 40, height: Int = 20) -> CGImage {
        let context = ImageCodec.canvas(width: width, height: height)!
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        context.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: width / 2, y: 0, width: width - width / 2, height: height))
        return context.makeImage()!
    }

    static func color(_ context: CGContext, at point: CGPoint) -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
        let pixels = context.data!.assumingMemoryBound(to: UInt8.self)
        let offset = (context.height - 1 - Int(point.y)) * context.bytesPerRow + Int(point.x) * 4
        return (pixels[offset], pixels[offset + 1], pixels[offset + 2], pixels[offset + 3])
    }

    static func reopen(_ editor: DocumentEditor) throws -> DocumentEditor {
        try FormsFixture.editor(editor.doc.saved())
    }

    static func render(_ annot: Annot, size: Int = 300) -> CGContext {
        let context = ImageCodec.canvas(width: size, height: size)!
        AppearanceRenderer().draw(annot, in: context)
        return context
    }
}

@MainActor
final class ArrangeTests: XCTestCase {
    func testRotateLeftWritesRotateKeySwapsBoxAndUndoes() throws {
        let editor = try FormsFixture.editor(FormsFixture.blank())
        let page = try XCTUnwrap(editor.doc.page(at: 0))
        let stamp = try XCTUnwrap(ImageStamp.annotation(ObjectsFixture.halves(), in: editor.doc, author: "Tester"))
        stamp.rect = CGRect(x: 100, y: 100, width: 80, height: 40)
        page.insert(stamp)

        Arrange.rotate([stamp], .left, editor: editor)

        XCTAssertEqual(stamp.rotation, 90)
        XCTAssertEqual(stamp.rect, CGRect(x: 120, y: 80, width: 40, height: 80))
        let drawn = ObjectsFixture.render(stamp)
        XCTAssertGreaterThan(ObjectsFixture.color(drawn, at: CGPoint(x: 140, y: 90)).r, 200)
        XCTAssertGreaterThan(ObjectsFixture.color(drawn, at: CGPoint(x: 140, y: 150)).b, 200)
        let doc = try Doc(data: editor.doc.saved())
        XCTAssertEqual(doc.page(at: 0)?.annots.first?.rotation, 90)

        editor.undoManager.undo()
        XCTAssertEqual(stamp.rotation, 0)
        XCTAssertEqual(stamp.rect, CGRect(x: 100, y: 100, width: 80, height: 40))
        XCTAssertEqual(editor.undoManager.redoActionName, String(localized: "Rotate"))
    }

    func testBringToFrontAndSendToBackReorderSavedAnnotsWithUndo() throws {
        let editor = try FormsFixture.editor(FormsFixture.blank())
        let page = try XCTUnwrap(editor.doc.page(at: 0))
        let shapes = ["A", "B", "C"].map { name in
            let shape = Annot.make("Square", rect: CGRect(x: 10, y: 10, width: 50, height: 50), in: editor.doc)
            shape.contents = name
            page.insert(shape)
            return shape
        }

        Arrange.order(shapes[2], front: false, editor: editor)
        XCTAssertEqual(page.annots.map(\.contents), ["C", "A", "B"])
        XCTAssertFalse(Arrange.canSendToBack(shapes[2]))
        Arrange.order(shapes[0], front: true, editor: editor)
        XCTAssertEqual(page.annots.map(\.contents), ["C", "B", "A"])
        XCTAssertFalse(Arrange.canBringToFront(shapes[0]))
        let again = try ObjectsFixture.reopen(editor)
        XCTAssertEqual(again.doc.page(at: 0)?.annots.map(\.contents), ["C", "B", "A"])

        editor.undoManager.undo()
        XCTAssertEqual(page.annots.map(\.contents), ["C", "A", "B"])
        editor.undoManager.undo()
        XCTAssertEqual(page.annots.map(\.contents), ["A", "B", "C"])
    }

    func testAlignedRectsMatchEachEdge() {
        let rects = [CGRect(x: 0, y: 0, width: 10, height: 10), CGRect(x: 30, y: 50, width: 20, height: 30)]
        XCTAssertEqual(Arrange.aligned(rects, to: .left).map(\.minX), [0, 0])
        XCTAssertEqual(Arrange.aligned(rects, to: .right).map(\.maxX), [50, 50])
        XCTAssertEqual(Arrange.aligned(rects, to: .top).map(\.minY), [0, 0])
        XCTAssertEqual(Arrange.aligned(rects, to: .bottom).map(\.maxY), [80, 80])
        XCTAssertEqual(Arrange.aligned(rects, to: .centerY).map(\.midY), [40, 40])
    }

    func testFittedShrinksThenShifts() {
        let page = CGRect(x: 0, y: 0, width: 100, height: 100)
        XCTAssertEqual(CGRect(x: 90, y: -5, width: 20, height: 10).clamped(in: page), CGRect(x: 80, y: 0, width: 20, height: 10))
        XCTAssertEqual(CGRect(x: 10, y: 10, width: 200, height: 50).clamped(in: page), CGRect(x: 0, y: 10, width: 100, height: 25))
    }
}
