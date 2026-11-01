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

    func testDocumentSnapshotCarriesAnnotations() throws {
        let document = PDFFileDocument()
        let editor = DocumentEditor(document: document.pdf, undoManager: UndoManager())
        let page = try XCTUnwrap(editor.document.page(at: 0))
        let square = PDFAnnotation(bounds: CGRect(x: 10, y: 10, width: 50, height: 50), forType: .square, withProperties: nil)
        editor.perform("Add Shape", on: 0, change: { _ in page.addAnnotation(square) }, revert: { _ in page.removeAnnotation(square) })

        let saved = try document.snapshot(contentType: .pdf)

        let reloaded = try XCTUnwrap(PDFDocument(data: saved)?.page(at: 0))
        XCTAssertEqual(reloaded.annotations.map(\.type), ["Square"])
    }

    func testOverlayShowsExistingAnnotationWhereItSitsOnThePage() async throws {
        let document = try XCTUnwrap(PDFDocument(data: makePDF(size: CGSize(width: 595, height: 842))))
        let square = PDFAnnotation(bounds: CGRect(x: 100, y: 600, width: 100, height: 100), forType: .square, withProperties: nil)
        square.color = .red
        square.interiorColor = .red
        try XCTUnwrap(document.page(at: 0)).addAnnotation(square)
        let url = try writePDF(XCTUnwrap(document.dataRepresentation()))

        let model = ReaderModel()
        try await model.open(Data(contentsOf: url), name: "editing").value
        let host = NSHostingView(rootView: DocumentScrollRepresentable(model: model))
        host.frame = NSRect(x: 0, y: 0, width: 800, height: 900)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFront(nil)
        defer { window.close() }
        var pageView: PageView?
        for _ in 0 ..< 40 where pageView == nil {
            try? await Task.sleep(nanoseconds: 50_000_000)
            pageView = find(PageView.self, in: host)
        }
        let page = try XCTUnwrap(pageView)
        try? await Task.sleep(nanoseconds: 200_000_000)

        let image = try render(page.overlay)
        let scale = CGFloat(image.width) / page.overlay.bounds.width
        let inside = try alpha(of: image, at: CGPoint(x: 150 * model.zoom * scale, y: (842 - 650) * model.zoom * scale))
        let outside = try alpha(of: image, at: CGPoint(x: 400 * model.zoom * scale, y: 600 * model.zoom * scale))
        XCTAssertGreaterThan(inside, 200)
        XCTAssertEqual(outside, 0)
    }

    func testDragSelectsTextAndDoubleClickSelectsWord() throws {
        let url = try writePDF(makeTextPDF("hello brave world"))
        let editor = try DocumentEditor(document: XCTUnwrap(PDFDocument(url: url)), undoManager: UndoManager())
        let page = try XCTUnwrap(editor.document.page(at: 0))
        let tool = editor.selectTool

        tool.begin(hit(page, CGPoint(x: 20, y: 105)), editor: editor)
        tool.drag(hit(page, CGPoint(x: 400, y: 105)), editor: editor)
        tool.end(hit(page, CGPoint(x: 400, y: 105)), editor: editor)
        XCTAssertEqual(tool.selection?.string?.trimmingCharacters(in: .whitespaces), "hello brave world")

        let wordX = try XCTUnwrap(try page.selection(for: (XCTUnwrap(page.string) as NSString).range(of: "brave"))).bounds(for: page).midX
        tool.begin(hit(page, CGPoint(x: wordX, y: 105), clicks: 2), editor: editor)
        XCTAssertEqual(tool.selection?.string, "brave")

        tool.begin(hit(page, CGPoint(x: 20, y: 400)), editor: editor)
        XCTAssertNil(tool.selection)
    }

    func testPointerMovesAndResizesAnnotationWithUndo() throws {
        let (editor, page, square) = try makeEditorWithSquare()
        let pointer = editor.pointer

        pointer.begin(hit(page, CGPoint(x: 30, y: 30)), editor: editor)
        pointer.drag(hit(page, CGPoint(x: 50, y: 40)), editor: editor)
        pointer.end(hit(page, CGPoint(x: 50, y: 40)), editor: editor)
        XCTAssertEqual(square.bounds, CGRect(x: 30, y: 20, width: 50, height: 50))

        pointer.begin(hit(page, CGPoint(x: 80, y: 70)), editor: editor)
        pointer.drag(hit(page, CGPoint(x: 100, y: 90)), editor: editor)
        pointer.end(hit(page, CGPoint(x: 100, y: 90)), editor: editor)
        XCTAssertEqual(square.bounds, CGRect(x: 30, y: 20, width: 70, height: 70))

        editor.undoManager.undo()
        XCTAssertEqual(square.bounds, CGRect(x: 30, y: 20, width: 50, height: 50))
        editor.undoManager.undo()
        XCTAssertEqual(square.bounds, CGRect(x: 10, y: 10, width: 50, height: 50))
    }

    func testDeleteKeyRemovesSelectedAnnotationWithUndo() throws {
        let (editor, page, _) = try makeEditorWithSquare()
        editor.pointer.begin(hit(page, CGPoint(x: 30, y: 30)), editor: editor)
        editor.pointer.end(hit(page, CGPoint(x: 30, y: 30)), editor: editor)

        let delete = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "\u{7f}",
            charactersIgnoringModifiers: "\u{7f}",
            isARepeat: false,
            keyCode: 51
        ))
        XCTAssertTrue(editor.tool.key(delete, editor: editor))
        XCTAssertTrue(page.annotations.isEmpty)
        editor.undoManager.undo()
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

    func testClickingGoToLinkNavigates() throws {
        let document = try XCTUnwrap(PDFDocument(data: makePDF(size: CGSize(width: 200, height: 200))))
        try document.insert(XCTUnwrap(PDFDocument(data: makePDF(size: CGSize(width: 200, height: 200)))?.page(at: 0)), at: 1)
        let editor = DocumentEditor(document: document, undoManager: UndoManager())
        let page = try XCTUnwrap(document.page(at: 0))
        let link = PDFAnnotation(bounds: CGRect(x: 10, y: 10, width: 50, height: 20), forType: .link, withProperties: nil)
        link.action = try PDFActionGoTo(destination: PDFDestination(page: XCTUnwrap(document.page(at: 1)), at: .zero))
        page.addAnnotation(link)
        var target: Int?
        let subscription = editor.navigation.sink { target = $0 }
        defer { subscription.cancel() }

        editor.pointer.begin(hit(page, CGPoint(x: 20, y: 20)), editor: editor)
        editor.pointer.end(hit(page, CGPoint(x: 20, y: 20)), editor: editor)

        XCTAssertEqual(target, 1)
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

    private func hit(_ page: PDFPage, _ point: CGPoint, clicks: Int = 1) -> PageHit {
        let event = NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            eventNumber: 0,
            clickCount: clicks,
            pressure: 1
        )!
        return PageHit(page: page, index: 0, point: point, zoom: 1, event: event)
    }

    private func makeTextPDF(_ text: String) -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 600, height: 500)
        let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
        context.beginPDFPage(nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 24)]))
        context.textPosition = CGPoint(x: 20, y: 100)
        CTLineDraw(line, context)
        context.endPDFPage()
        context.closePDF()
        return data as Data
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

    private func render(_ view: NSView) throws -> CGImage {
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        return try XCTUnwrap(rep.cgImage)
    }

    private func alpha(of image: CGImage, at point: CGPoint) throws -> Int {
        let data = try XCTUnwrap(image.dataProvider?.data)
        let bytes = try XCTUnwrap(CFDataGetBytePtr(data))
        let offset = Int(point.y) * image.bytesPerRow + Int(point.x) * 4
        return Int(bytes[offset + 3])
    }
}
