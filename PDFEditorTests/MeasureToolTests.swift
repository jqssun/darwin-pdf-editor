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

    func testPerimeterClosingAppendsStartVertex() throws {
        let (editor, session, page) = try makeSession()
        let tool = session.perimeter
        click(tool, page, 100, 100, editor)
        click(tool, page, 300, 100, editor)
        click(tool, page, 300, 300, editor)
        click(tool, page, 104, 102, editor)

        let perimeter = try XCTUnwrap(page.annotations.first as? PolyMeasureAnnotation)
        XCTAssertEqual(perimeter.kind, .perimeter)
        XCTAssertEqual(perimeter.vertices.last, CGPoint(x: 100, y: 100))
        XCTAssertEqual(perimeter.vertices.count, 4)
        XCTAssertEqual(perimeter.contents, millimeters.length(400 + 200 * 2.squareRoot()))
    }

    func testCloseDistanceIsMeasuredInViewPoints() throws {
        let (editor, session, page) = try makeSession()
        let tool = session.area
        for point in [(100, 100), (300, 100), (300, 300)] {
            click(tool, page, CGFloat(point.0), CGFloat(point.1), editor, zoom: 2)
        }
        click(tool, page, 115, 100, editor, zoom: 2)
        XCTAssertTrue(page.annotations.isEmpty)
        XCTAssertEqual(tool.placed, 4)
    }

    func testDraggingMovesTheVertexBeingAdded() throws {
        let (editor, session, page) = try makeSession()
        let tool = session.perimeter
        tool.begin(hit(page, 100, 100), editor: editor)
        tool.drag(hit(page, 150, 130), editor: editor)
        tool.drag(hit(page, 200, 150), editor: editor)
        tool.end(hit(page, 200, 150), editor: editor)
        XCTAssertEqual(tool.vertices, [CGPoint(x: 100, y: 100), CGPoint(x: 200, y: 150)])
    }

    func testSecondVertexTooCloseToStartIsDropped() throws {
        let (editor, session, page) = try makeSession()
        let tool = session.area
        click(tool, page, 100, 100, editor)
        click(tool, page, 105, 106, editor)
        XCTAssertEqual(tool.placed, 1)
    }

    func testUndoPerVertexAndEscapeCancels() throws {
        let (editor, session, page) = try makeSession()
        let tool = session.area
        click(tool, page, 100, 100, editor)
        click(tool, page, 300, 100, editor)
        click(tool, page, 300, 300, editor)
        editor.undoManager.undo()
        XCTAssertEqual(tool.placed, 2)
        editor.undoManager.undo()
        XCTAssertEqual(tool.placed, 1)
        editor.undoManager.redo()
        XCTAssertEqual(tool.vertices, [CGPoint(x: 100, y: 100), CGPoint(x: 300, y: 100)])

        XCTAssertTrue(try tool.key(key(53), editor: editor))
        XCTAssertEqual(tool.placed, 0)
        XCTAssertFalse(editor.undoManager.canUndo)
        XCTAssertFalse(editor.undoManager.canRedo)
        XCTAssertTrue(page.annotations.isEmpty)
    }

    func testReturnCompletesOnlyWithEnoughVertices() throws {
        let (editor, session, page) = try makeSession()
        let tool = session.area
        click(tool, page, 100, 100, editor)
        click(tool, page, 300, 100, editor)
        _ = try tool.key(key(36), editor: editor)
        XCTAssertTrue(page.annotations.isEmpty)
        XCTAssertFalse(tool.canComplete)
        click(tool, page, 300, 300, editor)
        XCTAssertTrue(try tool.key(key(36), editor: editor))
        XCTAssertEqual(page.annotations.count, 1)
    }

    func testClickOnAnotherPageCompletesShape() throws {
        let (editor, session, page) = try makeSession(pages: 2)
        let other = try XCTUnwrap(editor.document.page(at: 1))
        let tool = session.perimeter
        click(tool, page, 100, 100, editor)
        click(tool, page, 300, 100, editor)
        click(tool, other, 50, 50, editor, index: 1)
        XCTAssertEqual(page.annotations.count, 1)
        XCTAssertEqual(tool.placed, 0)
    }

    func testSnapsToAxesDiagonalsAndOtherVertices() throws {
        let (editor, session, page) = try makeSession()
        let origin = CGPoint.zero
        XCTAssertEqual(session.snap(CGPoint(x: 100, y: 10), from: origin, hit: hit(page, 0, 0)), CGPoint(x: 100, y: 0))
        XCTAssertEqual(session.snap(CGPoint(x: 10, y: 100), from: origin, hit: hit(page, 0, 0)), CGPoint(x: 0, y: 100))
        XCTAssertEqual(session.snap(CGPoint(x: 100, y: -90), from: origin, hit: hit(page, 0, 0)), CGPoint(x: 95, y: -95))
        XCTAssertEqual(session.snap(CGPoint(x: 100, y: 10), from: origin, hit: hit(page, 0, 0, zoom: 4)), CGPoint(x: 100, y: 10))
        XCTAssertEqual(session.snap(CGPoint(x: 100, y: 10), from: origin, hit: hit(page, 0, 0, option: true)), CGPoint(x: 100, y: 10))

        click(session.perimeter, page, 50, 50, editor)
        click(session.perimeter, page, 250, 50, editor)
        _ = try session.perimeter.key(key(36), editor: editor)
        XCTAssertEqual(session.snap(CGPoint(x: 255, y: 57), from: nil, hit: hit(page, 0, 0)), CGPoint(x: 250, y: 50))
        XCTAssertEqual(session.snap(CGPoint(x: 255, y: 57), from: nil, hit: hit(page, 0, 0, option: true)), CGPoint(x: 255, y: 57))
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

    func testPointerMovingCarriesGeometryAndResizeUpdatesCaption() throws {
        let (editor, session, page) = try makeSession()
        for point in [(100, 100), (300, 100), (300, 300), (100, 102)] {
            click(session.area, page, CGFloat(point.0), CGFloat(point.1), editor)
        }
        let area = try XCTUnwrap(page.annotations.first as? PolyMeasureAnnotation)
        let pointer = editor.pointer
        pointer.begin(hit(page, 280, 150), editor: editor)
        pointer.drag(hit(page, 290, 170), editor: editor)
        pointer.end(hit(page, 290, 170), editor: editor)
        XCTAssertEqual(area.vertices, [CGPoint(x: 110, y: 120), CGPoint(x: 310, y: 120), CGPoint(x: 310, y: 320)])
        editor.undoManager.undo()
        XCTAssertEqual(area.vertices[0].x, 100, accuracy: 1e-9)
        XCTAssertEqual(area.vertices[2].y, 300, accuracy: 1e-9)

        let line = DistanceAnnotation(from: CGPoint(x: 100, y: 400), to: CGPoint(x: 172, y: 400))
        session.add(line, on: page, at: 0, name: "Distance")
        XCTAssertEqual(line.contents, "25")
        let shape = AnnotationShape(line)
        shape.apply(
            to: line,
            bounds: CGRect(origin: line.bounds.origin, size: CGSize(width: line.bounds.width * 2, height: line.bounds.height))
        )
        XCTAssertNotEqual(line.contents, "25")
    }

    func testScaleChangeRecaptionsAllMeasurementsUndoably() throws {
        let (editor, session, page) = try makeSession()
        let line = DistanceAnnotation(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 172, y: 100))
        session.add(line, on: page, at: 0, name: "Distance")
        let poly = PolyMeasureAnnotation(
            kind: .area,
            vertices: [CGPoint(x: 0, y: 0), CGPoint(x: 72, y: 0), CGPoint(x: 72, y: 72), CGPoint(x: 0, y: 72)]
        )
        session.add(poly, on: page, at: 0, name: "Area")
        XCTAssertEqual(line.contents, "25")
        XCTAssertEqual(poly.contents, "645 mm²")

        var next = session.format
        next.scale = .oneToN(100)
        next.unit = .meters
        session.change(next, name: "Calibrate")
        XCTAssertEqual(line.contents, "2.54")
        XCTAssertEqual(poly.contents, "6.45 m²")
        XCTAssertEqual((line.value(forAnnotationKey: PDFAnnotationKey(rawValue: "/Measure")) as? [String: Any])?["/R"] as? String, "1:100")

        editor.undoManager.undo()
        XCTAssertEqual(session.format, millimeters)
        XCTAssertEqual(line.contents, "25")
        XCTAssertEqual(poly.contents, "645 mm²")
    }

    func testCalibrateWithTwoPointsAndKnownLength() throws {
        let (editor, session, page) = try makeSession()
        let tool = session.calibrate
        click(tool, page, 100, 100, editor)
        XCTAssertEqual(tool.step, .second)
        click(tool, page, 172, 100, editor)
        XCTAssertEqual(tool.step, .length)
        XCTAssertEqual(tool.text, "25 mm")

        tool.text = "2540"
        tool.apply(editor: editor)
        XCTAssertEqual(tool.step, .done)
        XCTAssertEqual(session.format.scale?.factor ?? 0, 100, accuracy: 1e-9)
        XCTAssertEqual(session.format.scaleText, "1:100")

        tool.reset(editor: editor)
        XCTAssertNil(session.format.scale)
        XCTAssertEqual(tool.step, .first)
    }

    func testManualImperialScale() throws {
        let (editor, session, _) = try makeSession(format: MeasureFormat(scale: nil, unit: .feet, style: .fractional, precision: 4))
        let tool = session.calibrate
        tool.manual(editor: editor)
        XCTAssertEqual(tool.numerator, "1\"")
        XCTAssertEqual(tool.denominator, "0'-1\"")
        tool.numerator = "1/4\""
        tool.denominator = "1'-0\""
        tool.applyManual()
        XCTAssertEqual(session.format.scaleText, "1/4\" = 1'-0\"")
        XCTAssertEqual(session.format.length(18), "1'")
    }

    func testMeasurementsRoundTripThroughDataRepresentation() throws {
        let (editor, session, page) = try makeSession(format: MeasureFormat(
            scale: .oneToN(100),
            unit: .meters,
            style: .fractional,
            precision: 4
        ))
        session.add(DistanceAnnotation(from: CGPoint(x: 100, y: 500), to: CGPoint(x: 300, y: 500)), on: page, at: 0, name: "Distance")
        let triangle = [CGPoint(x: 100, y: 100), CGPoint(x: 300, y: 100), CGPoint(x: 300, y: 300)]
        session.add(PolyMeasureAnnotation(kind: .area, vertices: triangle), on: page, at: 0, name: "Area")
        session.add(PolyMeasureAnnotation(kind: .perimeter, vertices: triangle + [triangle[0]]), on: page, at: 0, name: "Perimeter")

        let data = try XCTUnwrap(editor.document.dataRepresentation())
        let saved = try XCTUnwrap(PDFDocument(data: data)?.page(at: 0)).annotations
        XCTAssertEqual(saved.map(\.type), ["Line", "Polygon", "PolyLine"])

        let line = saved[0]
        XCTAssertEqual(value(line, "/IT") as? String, "/LineDimension")
        XCTAssertEqual((value(line, "/L") as? [NSNumber])?.map(\.doubleValue), [100, 500, 300, 500])
        XCTAssertEqual((value(line, "/LL") as? NSNumber)?.doubleValue, 3)
        XCTAssertEqual((value(line, "/LLE") as? NSNumber)?.doubleValue, 3)
        XCTAssertEqual(value(line, "/Cap") as? Bool, true)
        XCTAssertEqual(value(line, "/LE") as? [String], ["/ClosedArrow", "/ClosedArrow"])
        XCTAssertEqual(line.contents, "7.06")
        XCTAssertEqual(line.border?.lineWidth, 1.5)

        for (annotation, intent, vertices) in [
            (saved[1], "/PolygonDimension", triangle),
            (saved[2], "/PolyLineDimension", triangle + [triangle[0]])
        ] {
            XCTAssertEqual(value(annotation, "/IT") as? String, intent)
            XCTAssertEqual(
                (value(annotation, "/Vertices") as? [NSNumber])?.map(\.doubleValue),
                vertices.flatMap { [Double($0.x), Double($0.y)] }
            )
            let measure = try XCTUnwrap(value(annotation, "/Measure") as? [String: Any])
            XCTAssertEqual(measure["/Type"] as? String, "/Measure")
            XCTAssertEqual(measure["/Subtype"] as? String, "/RL")
            XCTAssertEqual(measure["/R"] as? String, "1:100")
        }
        XCTAssertEqual(saved[1].contents, MeasureFormat(scale: .oneToN(100), unit: .meters, style: .fractional, precision: 4).area(20000))
    }

    func testSavedAppearanceDrawsTheMeasurement() throws {
        let (editor, session, page) = try makeSession()
        session.add(
            PolyMeasureAnnotation(kind: .perimeter, vertices: [CGPoint(x: 100, y: 100), CGPoint(x: 300, y: 100)]),
            on: page,
            at: 0,
            name: "Perimeter"
        )
        let reloaded = try XCTUnwrap(PDFDocument(data: XCTUnwrap(editor.document.dataRepresentation()))?.page(at: 0))
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 600, height: 800, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(NSColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 600, height: 800))
        reloaded.draw(with: .mediaBox, to: context)
        let image = try XCTUnwrap(context.makeImage())
        let bytes = try XCTUnwrap(CFDataGetBytePtr(image.dataProvider?.data))
        func pixel(_ x: Int, _ y: Int) -> UInt8 {
            bytes[(image.height - 1 - y) * image.bytesPerRow + x * 4]
        }
        XCTAssertLessThan(pixel(200, 100), 200)
        XCTAssertEqual(pixel(200, 140), 255)
    }

    func testOpeningRecoversScaleAndKeepsSavedCaptions() throws {
        let (editor, session, page) = try makeSession(format: MeasureFormat(
            scale: .oneToN(50),
            unit: .meters,
            style: .fractional,
            precision: 4
        ))
        session.add(DistanceAnnotation(from: CGPoint(x: 100, y: 500), to: CGPoint(x: 300, y: 500)), on: page, at: 0, name: "Distance")
        let data = try XCTUnwrap(editor.document.dataRepresentation())

        let reopened = try DocumentEditor(document: XCTUnwrap(PDFDocument(data: data)), undoManager: UndoManager())
        let recovered = MeasureSession(editor: reopened)
        XCTAssertEqual(recovered.format.scale, .oneToN(50))
        XCTAssertEqual(recovered.format.unit, .meters)
        let line = try XCTUnwrap(reopened.document.page(at: 0)?.annotations.first as? DistanceAnnotation)
        XCTAssertEqual(line.contents, "3.53")
        XCTAssertEqual(line.from, CGPoint(x: 100, y: 500))
        XCTAssertNotNil(line.value(forAnnotationKey: PDFAnnotationKey(rawValue: "/Measure")))

        var next = recovered.format
        next.scale = .oneToN(100)
        recovered.change(next, name: "Calibrate")
        XCTAssertEqual(line.contents, "7.06")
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
