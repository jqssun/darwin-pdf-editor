import AppKit
@testable import PDFEditor
import PDFKit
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

    static func render(_ annotation: PDFAnnotation, size: Int = 300) -> CGContext {
        let context = ImageCodec.canvas(width: size, height: size)!
        annotation.draw(with: .cropBox, in: context)
        return context
    }

    static func render(_ page: PDFPage, size: Int = 300) -> CGContext {
        let context = ImageCodec.canvas(width: size, height: size)!
        page.draw(with: .cropBox, to: context)
        return context
    }

    static func hit(_ page: PDFPage, _ point: CGPoint, flags: NSEvent.ModifierFlags = []) -> PageHit {
        let event = NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: .zero,
            modifierFlags: flags,
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1
        )!
        return PageHit(page: page, index: 0, point: point, zoom: 1, event: event)
    }

    static func click(_ editor: DocumentEditor, _ page: PDFPage, _ point: CGPoint, flags: NSEvent.ModifierFlags = []) {
        editor.tool.begin(hit(page, point, flags: flags), editor: editor)
        editor.tool.end(hit(page, point, flags: flags), editor: editor)
    }

    static func drag(_ editor: DocumentEditor, _ page: PDFPage, from: CGPoint, to: CGPoint) {
        editor.tool.begin(hit(page, from), editor: editor)
        editor.tool.drag(hit(page, to), editor: editor)
        editor.tool.end(hit(page, to), editor: editor)
    }

    static func reopen(_ editor: DocumentEditor) throws -> DocumentEditor {
        try FormsFixture.editor(XCTUnwrap(editor.document.dataRepresentation()))
    }
}

@MainActor
final class ArrangeTests: XCTestCase {
    func testRotateLeftWritesRotateKeySwapsBoxAndUndoes() throws {
        let editor = try FormsFixture.editor(FormsFixture.blank())
        let page = try XCTUnwrap(editor.document.page(at: 0))
        let stamp = ImageStamp.annotation(ObjectsFixture.halves(), author: "Tester")
        stamp.bounds = CGRect(x: 100, y: 100, width: 80, height: 40)
        page.addAnnotation(stamp)

        Arrange.rotate([stamp], .left, editor: editor)

        XCTAssertEqual(stamp.rotation, 90)
        XCTAssertEqual(stamp.bounds, CGRect(x: 120, y: 80, width: 40, height: 80))
        let drawn = ObjectsFixture.render(stamp)
        XCTAssertGreaterThan(ObjectsFixture.color(drawn, at: CGPoint(x: 140, y: 90)).r, 200)
        XCTAssertGreaterThan(ObjectsFixture.color(drawn, at: CGPoint(x: 140, y: 150)).b, 200)
        let raw = try XCTUnwrap(FormsFixture.object(in: XCTUnwrap(editor.document.dataRepresentation()), containing: "/Subtype /Stamp"))
        XCTAssertTrue(raw.contains("/Rotate 90"), raw)

        editor.undoManager.undo()
        XCTAssertEqual(stamp.rotation, 0)
        XCTAssertEqual(stamp.bounds, CGRect(x: 100, y: 100, width: 80, height: 40))
        XCTAssertEqual(editor.undoManager.redoActionName, String(localized: "Rotate"))
    }

    func testBringToFrontAndSendToBackReorderSavedAnnotsWithUndo() throws {
        let editor = try FormsFixture.editor(FormsFixture.blank())
        let page = try XCTUnwrap(editor.document.page(at: 0))
        let shapes = ["A", "B", "C"].map { name in
            let shape = StyledAnnotation(.square, bounds: CGRect(x: 10, y: 10, width: 50, height: 50), author: "")
            shape.contents = name
            return shape
        }
        shapes.forEach(page.addAnnotation)

        Arrange.order(shapes[2], front: false, editor: editor)
        XCTAssertEqual(page.annotations.map(\.contents), ["C", "A", "B"])
        XCTAssertFalse(Arrange.canSendToBack(shapes[2]))
        Arrange.order(shapes[0], front: true, editor: editor)
        XCTAssertEqual(page.annotations.map(\.contents), ["C", "B", "A"])
        XCTAssertFalse(Arrange.canBringToFront(shapes[0]))
        let again = try ObjectsFixture.reopen(editor)
        XCTAssertEqual(again.document.page(at: 0)?.annotations.map(\.contents), ["C", "B", "A"])

        editor.undoManager.undo()
        XCTAssertEqual(page.annotations.map(\.contents), ["C", "A", "B"])
        editor.undoManager.undo()
        XCTAssertEqual(page.annotations.map(\.contents), ["A", "B", "C"])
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
