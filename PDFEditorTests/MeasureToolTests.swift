import AppKit
@testable import PDFEditor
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
        XCTAssertTrue(page.annots.isEmpty)
        click(tool, page, 110, 104, editor)

        let area = try XCTUnwrap(page.annots.first)
        XCTAssertEqual(MeasureKind(area), .area)
        XCTAssertEqual(area.vertices, [CGPoint(x: 100, y: 100), CGPoint(x: 300, y: 100), CGPoint(x: 300, y: 300)])
        XCTAssertEqual(area.contents, millimeters.area(20000))
        XCTAssertEqual(tool.placed, 0)
        editor.undoManager.undo()
        XCTAssertTrue(page.annots.isEmpty)
        XCTAssertFalse(editor.undoManager.canUndo)
    }

    func testDistanceToolCreatesDimensionLine() throws {
        let (editor, session, page) = try makeSession()
        let tool = session.distance
        tool.begin(hit(page, 100, 100), editor: editor)
        tool.drag(hit(page, 300, 104), editor: editor)
        tool.end(hit(page, 300, 104), editor: editor)

        let line = try XCTUnwrap(page.annots.first)
        XCTAssertEqual(MeasureKind(line), .distance)
        XCTAssertEqual(line.line?.start, CGPoint(x: 100, y: 100))
        XCTAssertEqual(line.line?.end, CGPoint(x: 300, y: 100))
        XCTAssertEqual(line.contents, "71")
        XCTAssertTrue(line.rect.contains(CGPoint(x: 200, y: 100)))

        tool.begin(hit(page, 100, 200), editor: editor)
        tool.end(hit(page, 110, 200), editor: editor)
        XCTAssertEqual(page.annots.count, 1)
    }

    private func makeSession() throws -> (DocumentEditor, MeasureSession, Page) {
        let doc = try Doc(data: makePDF())
        let undoManager = UndoManager()
        undoManager.groupsByEvent = false
        let editor = DocumentEditor(doc: doc, undoManager: undoManager)
        let session = editor.session(MeasureSession.self)
        session.change(millimeters, name: "Setup")
        undoManager.removeAllActions()
        return try (editor, session, XCTUnwrap(doc.page(at: 0)))
    }

    private func click(_ tool: PageTool, _ page: Page, _ x: CGFloat, _ y: CGFloat, _ editor: DocumentEditor) {
        tool.begin(hit(page, x, y), editor: editor)
        tool.end(hit(page, x, y), editor: editor)
    }

    private func hit(_ page: Page, _ x: CGFloat, _ y: CGFloat) -> PageHit {
        let event = NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1
        )!
        return PageHit(page: page, index: 0, point: CGPoint(x: x, y: y), zoom: 1, event: event)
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
