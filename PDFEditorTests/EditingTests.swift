import AppKit
import Combine
@testable import PDFEditor
import XCTest

@MainActor
final class EditingTests: XCTestCase {
    func testGeometryMapsRotatedPageCornersToViewSpace() throws {
        let doc = try Doc(data: makePDF(size: CGSize(width: 100, height: 200)))
        let page = try XCTUnwrap(doc.page(at: 0))
        page.setRotation(90)
        let geometry = PageGeometry(page: page, zoom: 2)

        XCTAssertEqual(geometry.viewPoint(CGPoint(x: 0, y: 0)), CGPoint(x: 0, y: 0))
        XCTAssertEqual(geometry.viewPoint(CGPoint(x: 100, y: 0)), CGPoint(x: 0, y: 200))
        XCTAssertEqual(geometry.viewPoint(CGPoint(x: 0, y: 200)), CGPoint(x: 400, y: 0))
        XCTAssertEqual(geometry.pagePoint(CGPoint(x: 400, y: 200)), CGPoint(x: 100, y: 200))
    }

    func testUndoAndRedoAnnotationChange() throws {
        let editor = try makeEditor()
        let page = try XCTUnwrap(editor.doc.page(at: 0))
        let square = Annot.make("Square", rect: CGRect(x: 10, y: 10, width: 50, height: 50), in: editor.doc)

        editor.add([square], to: page, name: "Add Shape")
        XCTAssertEqual(page.annots.count, 1)
        XCTAssertTrue(editor.undoManager.canUndo)

        editor.undoManager.undo()
        XCTAssertEqual(page.annots.count, 0)
        editor.undoManager.redo()
        XCTAssertEqual(page.annots.count, 1)
    }

    func testContentEditKeepsAnnotationsAndSignalsReload() throws {
        let editor = try makeEditor()
        let page = try XCTUnwrap(editor.doc.page(at: 0))
        let square = Annot.make("Square", rect: CGRect(x: 10, y: 10, width: 50, height: 50), in: editor.doc)
        page.insert(square)
        var reloads = 0
        let subscription = editor.contentChanged.sink { reloads += 1 }
        defer { subscription.cancel() }

        editor.perform("Recognize Text") {
            editor.store.update(page.ref) { $0["Contents"] = editor.store.add(.stream([:], Data("0 0 m".utf8))) }
        }

        XCTAssertEqual(editor.doc.page(at: 0), page)
        XCTAssertTrue(page.annots.contains(square))
        XCTAssertEqual(reloads, 1)
        editor.undoManager.undo()
        XCTAssertTrue(page.annots.contains(square))
        XCTAssertEqual(reloads, 2)
    }

    private func makeEditor() throws -> DocumentEditor {
        let undoManager = UndoManager()
        undoManager.groupsByEvent = false
        return try DocumentEditor(doc: Doc(data: makePDF(size: CGSize(width: 200, height: 200))), undoManager: undoManager)
    }

    private func makePDF(size: CGSize) -> Data {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: size)
        let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
        context.beginPDFPage(nil)
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }
}
