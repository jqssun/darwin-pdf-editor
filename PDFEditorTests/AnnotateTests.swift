import AppKit
import Metal
@testable import PDFEditor
import PDFKit
import QuartzCore
import XCTest

@MainActor
final class AnnotateTests: XCTestCase {
    private var settings: AnnotateSettings!
    private var suite: String!

    override func setUp() async throws {
        suite = "annotate-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.set("Tester", forKey: AnnotateSettings.authorKey)
        settings = AnnotateSettings(defaults: defaults)
    }

    override func tearDown() async throws {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    func testHighlightFromDraggedTextSerializesQuadsAuthorAndIdentity() throws {
        let (editor, page) = try makeEditor(makeTextPDF("hello brave world"))
        let tool = MarkupTool(.highlight, settings: settings)

        tool.begin(hit(page, CGPoint(x: 20, y: 105)), editor: editor)
        tool.drag(hit(page, CGPoint(x: 400, y: 105)), editor: editor)
        tool.end(hit(page, CGPoint(x: 400, y: 105)), editor: editor)

        XCTAssertNil(editor.selectTool.selection)
        let (data, reloaded) = try reload(editor)
        let highlight = try XCTUnwrap(reloaded.annotations.first)
        XCTAssertEqual(highlight.type, "Highlight")
        XCTAssertEqual(highlight.quadRects.count, 1)
        XCTAssertTrue(try XCTUnwrap(highlight.stroke).near(.yellow))
        XCTAssertEqual(highlight.userName, "Tester")
        XCTAssertEqual((highlight.value(forAnnotationKey: .name) as? String)?.count, 36)
        XCTAssertNotNil(highlight.creationDate)
        let raw = text(data)
        XCTAssertTrue(raw.contains("/Subtype /Highlight"))
        XCTAssertTrue(raw.contains("/QuadPoints"))
        XCTAssertFalse(raw.contains("/PDFEditorOpacity"))
    }

    func testEraserLeavesNonInkAnnotations() throws {
        let (editor, page) = try makeEditor(makePDF())
        let square = PDFAnnotation(bounds: CGRect(x: 40, y: 40, width: 40, height: 40), forType: .square, withProperties: nil)
        page.addAnnotation(square)
        let eraser = EraserTool(settings: settings)
        eraser.begin(hit(page, CGPoint(x: 40, y: 60)), editor: editor)
        eraser.end(hit(page, CGPoint(x: 80, y: 60)), editor: editor)
        XCTAssertEqual(page.annotations.count, 1)
    }

    func testCutSplitsSegmentsAtBrushEdge() {
        let cut = Geometry.cut(
            [[InkPoint(x: 0, y: 0, width: 1), InkPoint(x: 100, y: 0, width: 3)], [InkPoint(x: 50, y: 3, width: 1)]],
            at: CGPoint(x: 50, y: 0),
            radius: 10
        )
        XCTAssertEqual(cut.count, 2)
        XCTAssertEqual(cut[0], [InkPoint(x: 0, y: 0, width: 1), InkPoint(x: 40, y: 0, width: 1.8)])
        XCTAssertEqual(cut[1], [InkPoint(x: 60, y: 0, width: 2.2), InkPoint(x: 100, y: 0, width: 3)])
        XCTAssertEqual(
            Geometry.merge([
                CGRect(x: 0, y: 0, width: 10, height: 10),
                CGRect(x: 8, y: 1, width: 10, height: 10),
                CGRect(x: 0, y: 30, width: 5, height: 10)
            ]).count,
            2
        )
    }

    func testStandardStampRoundTripsAndAvoidsFullOverlap() throws {
        let (editor, page) = try makeEditor(makePDF())
        let approved = StampStyle.standard[0]
        let first = StampTool.place(approved, at: CGPoint(x: 100, y: 100), on: page, editor: editor, author: "Tester")
        let second = StampTool.place(approved, at: CGPoint(x: 100, y: 100), on: page, editor: editor, author: "Tester")

        XCTAssertEqual(first.bounds.height, 40)
        XCTAssertEqual(second.bounds, first.bounds.offsetBy(dx: StampTool.overlapStep, dy: -StampTool.overlapStep))

        let (data, reloaded) = try reload(editor)
        let raw = text(data)
        XCTAssertTrue(raw.contains("/Name /SBApproved"))
        XCTAssertTrue(raw.contains("/PDFEditorStamp"))
        let stamp = try XCTUnwrap(try StampStyle(XCTUnwrap(reloaded.annotations.first)))
        XCTAssertEqual(stamp.name, "SBApproved")
        XCTAssertEqual(stamp.shape, .box)
        XCTAssertTrue(try XCTUnwrap(stamp.textColor).near(RGBA(63, 107, 28)))
        XCTAssertTrue(try XCTUnwrap(stamp.start).near(RGBA(242, 247, 234, 216)))
        XCTAssertGreaterThan(try inkCount(XCTUnwrap(page.annotations.first), page: CGSize(width: 200, height: 200)), 100)
    }

    func testPressureCurveFollowsMouseTabletAndTrackpadInput() {
        XCTAssertEqual(InkPressure.factor(hit(PDFPage(), .zero).event, pressure: nil), 1.1, accuracy: 1e-9)
        for (pressure, factor) in [(0.0, 0.25), (0.4, 0.5), (0.8, 1.0), (1.0, 1.1)] {
            XCTAssertEqual(InkPressure.factor(tablet(PDFPage(), .zero, pressure: pressure).event, pressure: nil), factor, accuracy: 1e-6)
        }
        XCTAssertEqual(InkPressure.factor(tablet(PDFPage(), .zero, pressure: 1, subtype: 3).event, pressure: nil), 0.25, accuracy: 1e-9)
    }

    func testCloudBumpsReachRadiusBeyondShapeEdges() {
        let rect = CGRect(x: 0, y: 0, width: 120, height: 80)
        let box = Cloud.outline(rect, ellipse: false, width: 0, intensity: 2).boundingBoxOfPath
        XCTAssertEqual(box.minX, -8, accuracy: 0.5)
        XCTAssertEqual(box.maxY, 88, accuracy: 0.5)
        let oval = Cloud.outline(rect, ellipse: true, width: 0, intensity: 2).boundingBoxOfPath
        XCTAssertTrue(rect.insetBy(dx: -9.6, dy: -9.6).contains(oval))
        XCTAssertGreaterThan(oval.maxX, 125)
        XCTAssertLessThan(oval.minY, -5)
        XCTAssertEqual(Cloud.outline(rect, ellipse: false, width: 2, intensity: nil).boundingBoxOfPath, rect.insetBy(dx: 1, dy: 1))
    }

    private func makeEditor(_ data: Data) throws -> (DocumentEditor, PDFPage) {
        let undoManager = UndoManager()
        undoManager.groupsByEvent = false
        let editor = try DocumentEditor(document: XCTUnwrap(PDFDocument(data: data)), undoManager: undoManager)
        return try (editor, XCTUnwrap(editor.document.page(at: 0)))
    }

    private func reload(_ editor: DocumentEditor) throws -> (Data, PDFPage) {
        let data = try XCTUnwrap(editor.document.dataRepresentation())
        return try (data, XCTUnwrap(PDFDocument(data: data)?.page(at: 0)))
    }

    private func text(_ data: Data) -> String {
        String(decoding: data, as: UTF8.self).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private func hit(_ page: PDFPage, _ point: CGPoint, time: TimeInterval = 0) -> PageHit {
        let event = NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: .zero,
            modifierFlags: [],
            timestamp: time,
            windowNumber: 0,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1
        )!
        return PageHit(page: page, index: 0, point: point, zoom: 1, event: event)
    }

    private func bitmap(_ annotation: PDFAnnotation, page: CGSize) -> CGContext {
        let context = CGContext(
            data: nil,
            width: Int(page.width),
            height: Int(page.height),
            bitsPerComponent: 8,
            bytesPerRow: Int(page.width) * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        annotation.draw(with: .cropBox, in: context)
        return context
    }

    private func inkCount(_ annotation: PDFAnnotation, page: CGSize) -> Int {
        let context = bitmap(annotation, page: page)
        let bytes = context.data!.assumingMemoryBound(to: UInt8.self)
        return (0 ..< Int(page.width * page.height)).count { bytes[$0 * 4 + 3] > 0 }
    }

    private func tablet(_ page: PDFPage, _ point: CGPoint, pressure: Double, subtype: Int64 = 1) -> PageHit {
        let source = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDragged, mouseCursorPosition: .zero, mouseButton: .left)!
        source.setIntegerValueField(.mouseEventSubtype, value: subtype)
        source.setDoubleValueField(.mouseEventPressure, value: pressure)
        source.setDoubleValueField(.tabletEventPointPressure, value: pressure)
        return PageHit(page: page, index: 0, point: point, zoom: 1, event: NSEvent(cgEvent: source)!)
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

    private func makePDF() -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 200, height: 200)
        let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
        context.beginPDFPage(nil)
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }
}
