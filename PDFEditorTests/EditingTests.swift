import AppKit
@testable import PDFEditor
import PDFKit
import SwiftUI
import XCTest

@MainActor
final class EditingTests: XCTestCase {
    func testGeometryMapsRotatedPageCornersToViewSpace() throws {
        let page = try XCTUnwrap(PDFDocument(data: makePDF(size: CGSize(width: 100, height: 200)))?.page(at: 0))
        page.rotation = 90
        let geometry = PageGeometry(page: page, zoom: 2)

        XCTAssertEqual(geometry.viewPoint(CGPoint(x: 0, y: 0)), CGPoint(x: 0, y: 0))
        XCTAssertEqual(geometry.viewPoint(CGPoint(x: 100, y: 0)), CGPoint(x: 0, y: 200))
        XCTAssertEqual(geometry.viewPoint(CGPoint(x: 0, y: 200)), CGPoint(x: 400, y: 0))
        XCTAssertEqual(geometry.pagePoint(CGPoint(x: 400, y: 200)), CGPoint(x: 100, y: 200))
    }

    func testUndoAndRedoAnnotationChange() throws {
        let url = try writePDF(makePDF(size: CGSize(width: 200, height: 200)))
        let editor = try DocumentEditor(document: XCTUnwrap(PDFDocument(url: url)), undoManager: UndoManager())
        let page = try XCTUnwrap(editor.document.page(at: 0))
        let square = PDFAnnotation(bounds: CGRect(x: 10, y: 10, width: 50, height: 50), forType: .square, withProperties: nil)

        editor.perform("Add Shape", on: 0, change: { _ in page.addAnnotation(square) }, revert: { _ in page.removeAnnotation(square) })
        XCTAssertEqual(page.annotations.count, 1)
        XCTAssertTrue(editor.undoManager.canUndo)

        editor.undoManager.undo()
        XCTAssertEqual(page.annotations.count, 0)
        editor.undoManager.redo()
        XCTAssertEqual(page.annotations.count, 1)
    }

    func testReplacingPageCarriesAnnotationsAndSignalsReload() throws {
        let (editor, page, square) = try makeEditorWithSquare()
        let replacement = try XCTUnwrap(PDFDocument(data: makePDF(size: CGSize(width: 300, height: 300)))?.page(at: 0))
        var reloads = 0
        let subscription = editor.contentChanged.sink { reloads += 1 }
        defer { subscription.cancel() }

        editor.replacePage(at: 0, with: replacement, name: "Recognize Text")

        XCTAssertTrue(editor.document.page(at: 0) === replacement)
        XCTAssertTrue(replacement.annotations.contains(square))
        XCTAssertEqual(reloads, 1)
        editor.undoManager.undo()
        XCTAssertTrue(editor.document.page(at: 0) === page)
        XCTAssertTrue(page.annotations.contains(square))
        XCTAssertEqual(reloads, 2)
    }

    private func makeEditorWithSquare() throws -> (DocumentEditor, PDFPage, PDFAnnotation) {
        let document = try XCTUnwrap(PDFDocument(data: makePDF(size: CGSize(width: 200, height: 200))))
        let undoManager = UndoManager()
        undoManager.groupsByEvent = false
        let editor = DocumentEditor(document: document, undoManager: undoManager)
        let page = try XCTUnwrap(document.page(at: 0))
        let square = PDFAnnotation(bounds: CGRect(x: 10, y: 10, width: 50, height: 50), forType: .square, withProperties: nil)
        page.addAnnotation(square)
        return (editor, page, square)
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

    private func writePDF(_ data: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("editing-\(UUID().uuidString).pdf")
        try data.write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func find<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
        if let match = view as? T { return match }
        return view.subviews.lazy.compactMap { self.find(type, in: $0) }.first
    }
}
