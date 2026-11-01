import AppKit
@testable import PDFEditor
import PDFKit
import XCTest

@MainActor
final class AnnotateTests: XCTestCase {
    private var settings: AnnotateSettings!
    private var suite: String!

    override func setUp() async throws {
        suite = "annotate-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.set("Tester", forKey: "authorName")
        settings = AnnotateSettings(defaults: defaults)
    }

    override func tearDown() async throws {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    func testSettingsDefaultsPersistPerTool() throws {
        XCTAssertEqual(settings[.highlight].color, .yellow)
        XCTAssertEqual(settings[.underline].color, .red)
        XCTAssertEqual(settings[.rect].color, .red)
        XCTAssertEqual(settings[.rect].fill, .clear)
        XCTAssertEqual(settings[.rect].width, 3)
        XCTAssertEqual(settings[.text].font, "Helvetica")
        XCTAssertEqual(settings[.text].fontSize, 12)
        XCTAssertEqual(settings[.eraser].radius, 10)
        XCTAssertEqual(settings[.note].color, RGBA(252, 245, 164))
        XCTAssertEqual(settings.author, "Tester")

        settings[.pen].color = Palette.ink.colors[2]
        settings[.pen].width = 9
        settings.shape = .ellipse
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        XCTAssertNotNil(defaults.data(forKey: "toolbarToolParameters_pen"))
        let reread = AnnotateSettings(defaults: defaults)
        XCTAssertEqual(reread[.pen].color, Palette.ink.colors[2])
        XCTAssertEqual(reread[.pen].width, 9)
        XCTAssertEqual(reread.shape, .ellipse)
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

    func testOverlappingHighlightMergesIntoOneAndUndoRestores() throws {
        let (editor, page) = try makeEditor(makeTextPDF("hello brave world"))
        let string = try XCTUnwrap(page.string) as NSString
        let first = try XCTUnwrap(page.selection(for: string.range(of: "hello brave")))
        let second = try XCTUnwrap(page.selection(for: string.range(of: "brave world")))

        Markup.apply(.highlight, color: .yellow, to: first, editor: editor, author: "Tester")
        let firstBounds = try XCTUnwrap(page.annotations.first).bounds
        Markup.apply(.highlight, color: .green, to: second, editor: editor, author: "Tester")

        XCTAssertEqual(page.annotations.count, 1)
        let merged = try XCTUnwrap(page.annotations.first)
        XCTAssertEqual(merged.quadRects.count, 1)
        XCTAssertLessThanOrEqual(merged.bounds.minX, firstBounds.minX)
        XCTAssertGreaterThan(merged.bounds.maxX, firstBounds.maxX)
        XCTAssertTrue(try XCTUnwrap(merged.stroke).near(.green))

        Markup.apply(.underline, color: .red, to: second, editor: editor, author: "Tester")
        XCTAssertEqual(page.annotations.count, 2)

        editor.undoManager.undo()
        editor.undoManager.undo()
        XCTAssertEqual(page.annotations.count, 1)
        XCTAssertEqual(try XCTUnwrap(page.annotations.first).bounds, firstBounds)
    }

    func testSelectingMarkupToolHighlightsExistingSelection() throws {
        let (editor, page) = try makeEditor(makeTextPDF("hello brave world"))
        editor.selectTool.begin(hit(page, CGPoint(x: 20, y: 105)), editor: editor)
        editor.selectTool.drag(hit(page, CGPoint(x: 400, y: 105)), editor: editor)

        settings.underline = .squiggly
        Annotate.select(.underline, editor: editor, settings: settings)

        XCTAssertEqual(editor.mode, .annotate)
        XCTAssertEqual(Annotate.active(in: editor)?.button, .underline)
        XCTAssertEqual(page.annotations.map(\.type), ["Squiggly"])
    }

    func testSquigglyKeepsSubtypeAndDrawsAfterReloadAndMove() throws {
        let (editor, page) = try makeEditor(makeTextPDF("hello brave world"))
        let selection = try XCTUnwrap(try page.selection(for: (XCTUnwrap(page.string) as NSString).range(of: "brave")))
        Markup.apply(.squiggly, color: .red, to: selection, editor: editor, author: "Tester")

        let (data, _) = try reload(editor)
        XCTAssertTrue(text(data).contains("/Subtype /Squiggly"))
        let next = try DocumentEditor(document: XCTUnwrap(PDFDocument(data: data)), undoManager: UndoManager())
        let squiggly = try XCTUnwrap(next.document.page(at: 0)?.annotations.first)
        XCTAssertTrue(squiggly is StyledAnnotation)
        XCTAssertGreaterThan(inkCount(squiggly, page: CGSize(width: 600, height: 500)), 0)

        squiggly.bounds = squiggly.bounds.offsetBy(dx: 0, dy: 100)
        let resaved = try XCTUnwrap(try PDFDocument(data: XCTUnwrap(next.document.dataRepresentation())))
        let moved = try XCTUnwrap(resaved.page(at: 0)?.annotations.first)
        XCTAssertGreaterThan(inkCount(moved, page: CGSize(width: 600, height: 500)), 0)
    }

    func testPenJoinsStrokesWithinWindowAndStartsNewOneAfter() throws {
        let (editor, page) = try makeEditor(makePDF())
        let pen = PenTool(settings: settings)

        stroke(pen, editor, page, from: CGPoint(x: 10, y: 10), to: CGPoint(x: 50, y: 50), at: 100)
        stroke(pen, editor, page, from: CGPoint(x: 60, y: 10), to: CGPoint(x: 90, y: 40), at: 101)
        XCTAssertEqual(page.annotations.count, 1)
        XCTAssertEqual(page.annotations.first?.strokes.count, 2)

        stroke(pen, editor, page, from: CGPoint(x: 10, y: 100), to: CGPoint(x: 50, y: 150), at: 105)
        XCTAssertEqual(page.annotations.count, 2)

        settings[.pen].color = .black
        stroke(pen, editor, page, from: CGPoint(x: 10, y: 160), to: CGPoint(x: 50, y: 170), at: 105.5)
        XCTAssertEqual(page.annotations.count, 3)

        editor.undoManager.undo()
        editor.undoManager.undo()
        editor.undoManager.undo()
        XCTAssertEqual(page.annotations.first?.strokes.count, 1)

        let (data, reloaded) = try reload(editor)
        let ink = try XCTUnwrap(reloaded.annotations.first)
        XCTAssertEqual(ink.type, "Ink")
        XCTAssertEqual(ink.border?.lineWidth, 3)
        XCTAssertTrue(try XCTUnwrap(ink.stroke).near(.red))
        XCTAssertEqual(ink.strokes.first?.first, CGPoint(x: 10, y: 10))
        XCTAssertTrue(text(data).contains("/InkList"))
    }

    func testEraserCutsInkAndRemovesFullyErasedStrokesAsOneUndoStep() throws {
        let (editor, page) = try makeEditor(makePDF())
        let pen = PenTool(settings: settings)
        stroke(pen, editor, page, from: CGPoint(x: 10, y: 50), to: CGPoint(x: 110, y: 50), at: 1)
        let ink = try XCTUnwrap(page.annotations.first)
        let eraser = EraserTool(settings: settings)

        eraser.begin(hit(page, CGPoint(x: 60, y: 40)), editor: editor)
        eraser.drag(hit(page, CGPoint(x: 60, y: 60)), editor: editor)
        eraser.end(hit(page, CGPoint(x: 60, y: 60)), editor: editor)

        XCTAssertEqual(ink.strokes.count, 2)
        XCTAssertEqual(try XCTUnwrap(ink.strokes.first?.last?.x), 50, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(ink.strokes.last?.first?.x), 70, accuracy: 0.01)

        eraser.begin(hit(page, CGPoint(x: 0, y: 50)), editor: editor)
        eraser.drag(hit(page, CGPoint(x: 120, y: 50)), editor: editor)
        eraser.end(hit(page, CGPoint(x: 120, y: 50)), editor: editor)
        XCTAssertTrue(page.annotations.isEmpty)

        editor.undoManager.undo()
        XCTAssertEqual(page.annotations.count, 1)
        XCTAssertEqual(ink.strokes.count, 2)
        editor.undoManager.undo()
        XCTAssertEqual(ink.strokes.count, 1)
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
        let cut = Geometry.cut([[CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0)], [CGPoint(x: 50, y: 3)]], at: CGPoint(x: 50, y: 0), radius: 10)
        XCTAssertEqual(cut.count, 2)
        XCTAssertEqual(cut[0], [CGPoint(x: 0, y: 0), CGPoint(x: 40, y: 0)])
        XCTAssertEqual(cut[1], [CGPoint(x: 60, y: 0), CGPoint(x: 100, y: 0)])
        XCTAssertEqual(
            Geometry.merge([
                CGRect(x: 0, y: 0, width: 10, height: 10),
                CGRect(x: 8, y: 1, width: 10, height: 10),
                CGRect(x: 0, y: 30, width: 5, height: 10)
            ]).count,
            2
        )
    }

    func testRectangleWithOpacityKeepsFillRulesAndDrawsTranslucentAfterReload() throws {
        let (editor, page) = try makeEditor(makePDF())
        settings[.rect].opacity = 0.5
        let tool = ShapeTool(.rect, settings: settings)
        tool.begin(hit(page, CGPoint(x: 20, y: 20)), editor: editor)
        tool.drag(hit(page, CGPoint(x: 120, y: 70)), editor: editor)
        tool.end(hit(page, CGPoint(x: 120, y: 70)), editor: editor)

        settings[.ellipse].fill = Palette.fill.colors[3]
        settings[.ellipse].color = .clear
        let oval = ShapeTool(.ellipse, settings: settings)
        oval.begin(hit(page, CGPoint(x: 150, y: 150)), editor: editor)
        oval.end(hit(page, CGPoint(x: 150, y: 150)), editor: editor)

        let (data, reloaded) = try reload(editor)
        let square = try XCTUnwrap(reloaded.annotations.first { $0.type == "Square" })
        XCTAssertEqual(square.bounds, CGRect(x: 20, y: 20, width: 100, height: 50))
        XCTAssertEqual(square.opacity, 0.5)
        XCTAssertNil(square.fill)
        XCTAssertEqual(square.border?.lineWidth, 3)
        let circle = try XCTUnwrap(reloaded.annotations.first { $0.type == "Circle" })
        XCTAssertEqual(circle.bounds.size, CGSize(width: ShapeTool.defaultSize, height: ShapeTool.defaultSize))
        XCTAssertTrue(try XCTUnwrap(circle.fill).near(Palette.fill.colors[3]))
        XCTAssertEqual(circle.opacity, 1)
        XCTAssertNil(circle.stroke)
        XCTAssertTrue(text(data).contains("/IC"))

        let next = try DocumentEditor(document: XCTUnwrap(PDFDocument(data: data)), undoManager: UndoManager())
        let styled = try XCTUnwrap(next.document.page(at: 0)?.annotations.first { $0.type == "Square" })
        let alpha = try pixelAlpha(styled, at: CGPoint(x: 21, y: 45), page: CGSize(width: 200, height: 200))
        XCTAssertEqual(Double(alpha), 128, accuracy: 20)
    }

    func testLineArrowAndDoubleArrowEndings() throws {
        let (editor, page) = try makeEditor(makePDF())
        for (kind, y) in [(ShapeKind.line, 20.0), (.arrow, 60), (.doubleArrow, 100)] {
            let tool = ShapeTool(kind, settings: settings)
            tool.begin(hit(page, CGPoint(x: 20, y: y)), editor: editor)
            tool.end(hit(page, CGPoint(x: 150, y: y + 10)), editor: editor)
        }
        let (_, reloaded) = try reload(editor)
        let lines = reloaded.annotations.filter { $0.type == "Line" }.sorted { $0.bounds.minY < $1.bounds.minY }
        XCTAssertEqual(lines.map(\.startLineStyle), [.none, .none, .openArrow])
        XCTAssertEqual(lines.map(\.endLineStyle), [.none, .openArrow, .openArrow])
        let start = CGPoint(x: lines[1].bounds.minX + lines[1].startPoint.x, y: lines[1].bounds.minY + lines[1].startPoint.y)
        XCTAssertEqual(start.x, 20, accuracy: 0.5)
        XCTAssertEqual(start.y, 60, accuracy: 0.5)
        XCTAssertEqual(lines.compactMap { ToolKind($0) }, [.line, .arrow, .arrow])
    }

    func testFreeTextCreateEditAndDeleteWithUndo() throws {
        let (editor, page) = try makeEditor(makePDF())
        let tool = TextBoxTool(settings: settings)
        let rect = FreeTextLayout.fit("Hello", font: settings[.text].nsFont, topLeft: CGPoint(x: 20, y: 180), maxWidth: 180)

        let created = try XCTUnwrap(tool.commit("Hello", rect: rect, on: page, existing: nil, editor: editor))
        XCTAssertNil(tool.commit("  ", rect: rect, on: page, existing: nil, editor: editor))
        XCTAssertEqual(page.annotations.count, 1)

        let (data, reloaded) = try reload(editor)
        let box = try XCTUnwrap(reloaded.annotations.first)
        XCTAssertEqual(box.type, "FreeText")
        XCTAssertEqual(box.contents, "Hello")
        XCTAssertEqual(box.textStyle.font.pointSize, 12)
        XCTAssertEqual(box.textStyle.font.fontName, "Helvetica")
        XCTAssertTrue(RGBA(box.textStyle.color).near(.red))
        XCTAssertTrue(try XCTUnwrap(box.stroke).near(.red))
        XCTAssertNil(box.fill)
        XCTAssertTrue(text(data).contains("font-family: Helvetica; font-size: 12pt; color: #FF0000"))

        tool.commit("Hello there", rect: rect.insetBy(dx: -10, dy: 0), on: page, existing: created, editor: editor)
        XCTAssertEqual(created.contents, "Hello there")
        tool.commit("", rect: rect, on: page, existing: created, editor: editor)
        XCTAssertTrue(page.annotations.isEmpty)
        editor.undoManager.undo()
        editor.undoManager.undo()
        XCTAssertEqual(created.contents, "Hello")
        XCTAssertEqual(created.bounds, rect)
    }

    func testFreeTextBackgroundWritesInteriorColorAndDraws() throws {
        let (editor, page) = try makeEditor(makePDF())
        settings[.text].fill = Palette.fill.colors[2]
        let rect = CGRect(x: 20, y: 20, width: 80, height: 30)
        TextBoxTool(settings: settings).commit("Hi", rect: rect, on: page, existing: nil, editor: editor)

        let (data, reloaded) = try reload(editor)
        XCTAssertTrue(text(data).contains("/IC"))
        XCTAssertTrue(try XCTUnwrap(reloaded.annotations.first?.fill).near(Palette.fill.colors[2]))
        let drawn = try XCTUnwrap(page.annotations.first)
        XCTAssertEqual(try pixelAlpha(drawn, at: CGPoint(x: 95, y: 22), page: CGSize(width: 200, height: 200)), 255)
    }

    func testNoteSerializesCommentIconFlagsAndPopup() throws {
        let (editor, page) = try makeEditor(makePDF())
        let tool = NoteTool(settings: settings)
        XCTAssertNil(tool.commit("", at: CGPoint(x: 50, y: 50), on: page, existing: nil, editor: editor))
        let note = try XCTUnwrap(tool.commit("Remember", at: CGPoint(x: 50, y: 50), on: page, existing: nil, editor: editor))

        XCTAssertEqual(note.bounds, CGRect(x: 41, y: 41, width: 18, height: 18))
        let popup = try XCTUnwrap(note.popup)
        XCTAssertEqual(popup.bounds, CGRect(x: 0, y: 0, width: 180, height: 120))
        XCTAssertEqual(
            NoteTool.popupRect(beside: CGRect(x: 10, y: 150, width: 18, height: 18), in: CGRect(x: 0, y: 0, width: 600, height: 800)),
            CGRect(x: 28, y: 48, width: 180, height: 120)
        )

        let (data, reloaded) = try reload(editor)
        let raw = text(data)
        XCTAssertTrue(raw.contains("/Name /Comment"))
        XCTAssertTrue(raw.contains("/F 28"))
        XCTAssertTrue(raw.contains("/Subtype /Popup"))
        XCTAssertTrue(raw.contains("/Parent"))
        let text = try XCTUnwrap(reloaded.annotations.first { $0.type == "Text" })
        XCTAssertEqual(text.contents, "Remember")
        XCTAssertTrue(try XCTUnwrap(text.stroke).near(RGBA(252, 245, 164)))

        tool.commit("Changed", at: .zero, on: page, existing: note, editor: editor)
        editor.undoManager.undo()
        XCTAssertEqual(note.contents, "Remember")
        editor.undoManager.undo()
        XCTAssertFalse(page.annotations.contains(note))
        XCTAssertFalse(page.annotations.contains(popup))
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

    func testCustomDynamicStampKeepsDateFormatAndShowsTwoLines() throws {
        let (editor, page) = try makeEditor(makePDF())
        let custom = StampStyle.custom("PAID (late) é", preset: StampStyle.presets[2], date: true, time: false)
        let annotation = StampTool.place(custom, at: CGPoint(x: 100, y: 100), on: page, editor: editor, author: "Tester")

        XCTAssertEqual(annotation.bounds.height, 55)
        let (data, reloaded) = try reload(editor)
        XCTAssertTrue(text(data).contains("/Name /Custom"))
        let stamp = try XCTUnwrap(try StampStyle(XCTUnwrap(reloaded.annotations.first)))
        XCTAssertEqual(stamp.text, "PAID (late) é")
        XCTAssertTrue(stamp.date)
        XCTAssertFalse(stamp.time)
        XCTAssertEqual(stamp.shape, .box)
        XCTAssertEqual(stamp.lines(at: Date()).count, 2)
    }

    func testPropertiesChangeOnSelectedAnnotationIsUndoable() throws {
        let (editor, page) = try makeEditor(makePDF())
        let square = ShapeTool(.rect, settings: settings).make(
            from: CGPoint(x: 10, y: 10),
            to: CGPoint(x: 60, y: 60),
            params: settings[.rect],
            author: "Tester"
        )
        page.addAnnotation(square)
        editor.pointer.begin(hit(page, CGPoint(x: 30, y: 30)), editor: editor)
        editor.pointer.end(hit(page, CGPoint(x: 30, y: 30)), editor: editor)
        let selected = try XCTUnwrap(editor.pointer.selected)
        let kind = try XCTUnwrap(ToolKind(selected))
        XCTAssertEqual(kind, .rect)

        var params = ToolParams(selected, kind: kind, base: settings[kind])
        params.color = .black
        params.width = 9
        params.opacity = 0.25
        params.border = .dotted
        Properties.change(selected, editor: editor) { params.apply(to: $0, kind: kind) }

        XCTAssertTrue(try XCTUnwrap(selected.stroke).near(.black))
        XCTAssertEqual(selected.border?.lineWidth, 9)
        XCTAssertEqual(selected.dash, BorderStyle.dotted.dash)
        XCTAssertEqual(selected.opacity, 0.25)
        editor.undoManager.undo()
        XCTAssertTrue(try XCTUnwrap(selected.stroke).near(.red))
        XCTAssertEqual(selected.border?.lineWidth, 3)
        XCTAssertEqual(selected.opacity, 1)
    }

    func testColorShortcutsSetActiveToolColor() throws {
        let (editor, _) = try makeEditor(makePDF())
        Annotate.select(.highlight, editor: editor, settings: settings)
        Annotate.color(2, editor: editor, settings: settings)
        XCTAssertEqual(settings[.highlight].color, .orange)
        Annotate.color(nil, editor: editor, settings: settings)
        XCTAssertEqual(settings[.highlight].color, .violet)
        Annotate.toggle(.highlight, editor: editor, settings: settings)
        XCTAssertTrue(editor.tool === editor.pointer)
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

    private func stroke(_ pen: PenTool, _ editor: DocumentEditor, _ page: PDFPage, from: CGPoint, to: CGPoint, at time: TimeInterval) {
        pen.begin(hit(page, from, time: time), editor: editor)
        pen.drag(hit(page, CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2), time: time + 0.1), editor: editor)
        pen.end(hit(page, to, time: time + 0.2), editor: editor)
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

    private func pixelAlpha(_ annotation: PDFAnnotation, at point: CGPoint, page: CGSize) throws -> UInt8 {
        let context = bitmap(annotation, page: page)
        let bytes = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        return bytes[(Int(page.height) - 1 - Int(point.y)) * context.bytesPerRow + Int(point.x) * 4 + 3]
    }

    private func inkCount(_ annotation: PDFAnnotation, page: CGSize) -> Int {
        let context = bitmap(annotation, page: page)
        let bytes = context.data!.assumingMemoryBound(to: UInt8.self)
        return (0 ..< Int(page.width * page.height)).count { bytes[$0 * 4 + 3] > 0 }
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
