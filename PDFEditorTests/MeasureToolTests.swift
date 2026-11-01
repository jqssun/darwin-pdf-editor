import AppKit
@testable import PDFEditor
import PDFKit
import XCTest

@MainActor
final class MeasureToolTests: XCTestCase {
    private let millimeters = MeasureFormat(scale: nil, unit: .millimeters, style: .fractional, precision: 4)

    override func setUp() {
        super.setUp()
        let keys = ["PDFEditor.measure.unit", "PDFEditor.measure.style", "PDFEditor.measure.precision"]
        let saved = keys.map { UserDefaults.standard.object(forKey: $0) }
        addTeardownBlock {
            for (key, value) in zip(keys, saved) {
                UserDefaults.standard.set(value, forKey: key)
            }
        }
    }

    func testAreaClosesWhenReleasedNearStart() throws {
        let (editor, session, page) = try makeSession()
        let tool = session.area
        click(tool, page, 100, 100, editor)
        XCTAssertEqual(tool.vertices, [CGPoint(x: 100, y: 100)])
        click(tool, page, 300, 100, editor)
        click(tool, page, 300, 300, editor)
        XCTAssertTrue(page.annotations.isEmpty)
        click(tool, page, 110, 104, editor)

        let area = try XCTUnwrap(page.annotations.first as? PolyMeasureAnnotation)
        XCTAssertEqual(area.kind, .area)
        XCTAssertEqual(area.vertices, [CGPoint(x: 100, y: 100), CGPoint(x: 300, y: 100), CGPoint(x: 300, y: 300)])
        XCTAssertEqual(area.contents, millimeters.area(20000))
        XCTAssertEqual(tool.placed, 0)
        editor.undoManager.undo()
        XCTAssertTrue(page.annotations.isEmpty)
        XCTAssertFalse(editor.undoManager.canUndo)
    }

    func testDistanceToolCreatesDimensionLine() throws {
        let (editor, session, page) = try makeSession()
        let tool = session.distance
        tool.begin(hit(page, 100, 100), editor: editor)
        tool.drag(hit(page, 300, 104), editor: editor)
        tool.end(hit(page, 300, 104), editor: editor)

        let line = try XCTUnwrap(page.annotations.first as? DistanceAnnotation)
        XCTAssertEqual(line.from, CGPoint(x: 100, y: 100))
        XCTAssertEqual(line.to, CGPoint(x: 300, y: 100))
        XCTAssertEqual(line.contents, "71")
        XCTAssertTrue(line.bounds.contains(CGPoint(x: 200, y: 100)))

        tool.begin(hit(page, 100, 200), editor: editor)
        tool.end(hit(page, 110, 200), editor: editor)
        XCTAssertEqual(page.annotations.count, 1)
    }

    private func makeSession(pages: Int = 1, format: MeasureFormat? = nil) throws -> (DocumentEditor, MeasureSession, PDFPage) {
        let document = try XCTUnwrap(PDFDocument(data: makePDF()))
        for index in 1 ..< pages {
            try document.insert(XCTUnwrap(PDFDocument(data: makePDF())?.page(at: 0)), at: index)
        }
        let undoManager = UndoManager()
        undoManager.groupsByEvent = false
        let editor = DocumentEditor(document: document, undoManager: undoManager)
        let session = MeasureSession(editor: editor)
        session.change(format ?? millimeters, name: "Setup")
        undoManager.removeAllActions()
        return try (editor, session, XCTUnwrap(document.page(at: 0)))
    }

    private func click(
        _ tool: PageTool,
        _ page: PDFPage,
        _ x: CGFloat,
        _ y: CGFloat,
        _ editor: DocumentEditor,
        zoom: CGFloat = 1,
        index: Int = 0
    ) {
        tool.begin(hit(page, x, y, zoom: zoom, index: index), editor: editor)
        tool.end(hit(page, x, y, zoom: zoom, index: index), editor: editor)
    }

    private func hit(_ page: PDFPage, _ x: CGFloat, _ y: CGFloat, zoom: CGFloat = 1, index: Int = 0, option: Bool = false) -> PageHit {
        let event = NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: .zero,
            modifierFlags: option ? [.option] : [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1
        )!
        return PageHit(page: page, index: index, point: CGPoint(x: x, y: y), zoom: zoom, event: event)
    }

    private func key(_ code: UInt16) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "x",
            charactersIgnoringModifiers: "x",
            isARepeat: false,
            keyCode: code
        ))
    }

    private func value(_ annotation: PDFAnnotation, _ key: String) -> Any? {
        annotation.value(forAnnotationKey: PDFAnnotationKey(rawValue: key))
    }

    private func makePDF() -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 600, height: 800)
        let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
        context.beginPDFPage(nil)
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }
}
