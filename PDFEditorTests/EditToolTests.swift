import AppKit
@testable import PDFEditor
import PDFKit
import XCTest

@MainActor
final class EditToolTests: XCTestCase {
    override func tearDown() {
        for key in [
            EditSettings.tool,
            EditSettings.redactStyle,
            EditSettings.linkType,
            EditSettings.fontName,
            EditSettings.fontSize,
            EditSettings.color,
            EditSettings.alignment
        ] {
            UserDefaults.standard.removeObject(forKey: key)
        }
        super.tearDown()
    }

    private func session(_ pages: [Data]) -> EditSession {
        let document = PDFDocument()
        let sources = pages.compactMap { PDFDocument(data: $0) }
        for (index, source) in sources.enumerated() {
            document.insert(source.page(at: 0)!, at: index)
        }
        let undo = UndoManager()
        undo.groupsByEvent = false
        let data = withExtendedLifetime(sources) { document.dataRepresentation()! }
        return EditSession(editor: DocumentEditor(document: PDFDocument(data: data)!, undoManager: undo))
    }

    private func hit(_ session: EditSession, _ point: CGPoint, page index: Int = 0, flags: NSEvent.ModifierFlags = []) -> PageHit {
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
        return PageHit(page: session.editor.document.page(at: index)!, index: index, point: point, zoom: 1, event: event)
    }

    private func gesture(
        _ tool: PageTool,
        _ session: EditSession,
        from start: CGPoint,
        to end: CGPoint,
        flags: NSEvent.ModifierFlags = []
    ) {
        tool.begin(hit(session, start, flags: flags), editor: session.editor)
        tool.drag(hit(session, end, flags: flags), editor: session.editor)
        tool.end(hit(session, end, flags: flags), editor: session.editor)
    }

    func testLinkToolCreatesLinkAndEditsDestinationsWithUndo() throws {
        let session = session([
            EditFixture.text("first page", at: CGPoint(x: 72, y: 700)),
            EditFixture.text("second", at: CGPoint(x: 72, y: 700))
        ])
        let tool = session.link
        tool.pasteboard = NSPasteboard(name: NSPasteboard.Name(UUID().uuidString))
        let page = try XCTUnwrap(session.editor.document.page(at: 0))

        gesture(tool, session, from: CGPoint(x: 100, y: 100), to: CGPoint(x: 200, y: 130))

        let link = try XCTUnwrap(page.annotations.first { $0.type == "Link" })
        XCTAssertEqual(link.bounds, CGRect(x: 100, y: 100, width: 100, height: 30))
        XCTAssertNil(link.action)
        XCTAssertTrue(tool.selected === link)
        tool.link(toPage: 1)
        XCTAssertEqual(tool.target, 1)
        tool.link(to: "https://example.com")
        XCTAssertEqual(tool.url, "https://example.com")
        session.editor.undoManager.undo()
        XCTAssertEqual(tool.target, 1)
        tool.delete()
        XCTAssertFalse(page.annotations.contains(link))
        session.editor.undoManager.undo()
        XCTAssertTrue(page.annotations.contains(link))
    }

    func testLinkToolUsesTextSelectionAndPickedPoint() throws {
        let session = session([
            EditFixture.text("linked words", at: CGPoint(x: 72, y: 700)),
            EditFixture.text("target", at: CGPoint(x: 72, y: 700))
        ])
        let tool = session.link
        tool.pasteboard = NSPasteboard(name: NSPasteboard.Name(UUID().uuidString))
        let page = try XCTUnwrap(session.editor.document.page(at: 0))
        let words = try XCTUnwrap(page.selection(for: NSRange(location: 0, length: 12))).bounds(for: page)

        gesture(tool, session, from: CGPoint(x: words.minX + 2, y: words.midY), to: CGPoint(x: words.maxX - 1, y: words.midY))

        let link = try XCTUnwrap(page.annotations.first { $0.type == "Link" })
        XCTAssertEqual(link.bounds.midY, words.midY, accuracy: 2)
        XCTAssertGreaterThan(link.bounds.width, words.width * 0.8)
        tool.pickDestination()
        tool.begin(hit(session, CGPoint(x: 50, y: 60), page: 1), editor: session.editor)
        let destination = try XCTUnwrap((link.action as? PDFActionGoTo)?.destination)
        XCTAssertEqual(destination.point, CGPoint(x: 50, y: 60))
        XCTAssertEqual(tool.target, 1)
    }

    func testRedactToolRemovesTextAndContainedLinksInOneUndoStep() throws {
        let session = session([EditFixture.text("secret word", at: CGPoint(x: 100, y: 500))])
        let original = try XCTUnwrap(session.editor.document.page(at: 0))
        let inside = PDFAnnotation(bounds: CGRect(x: 100, y: 495, width: 40, height: 20), forType: .link, withProperties: nil)
        let outside = PDFAnnotation(bounds: CGRect(x: 300, y: 300, width: 40, height: 20), forType: .link, withProperties: nil)
        original.addAnnotation(inside)
        original.addAnnotation(outside)
        let word = try XCTUnwrap(original.selection(for: NSRange(location: 0, length: 6))).bounds(for: original)

        gesture(session.redact, session, from: CGPoint(x: word.minX - 10, y: word.maxY + 10), to: CGPoint(x: word.maxX, y: word.minY - 10))

        let page = try XCTUnwrap(session.editor.document.page(at: 0))
        XCTAssertFalse(page === original)
        XCTAssertFalse(page.string?.contains("secret") ?? true)
        XCTAssertTrue(page.string?.contains("word") ?? false)
        XCTAssertEqual(page.annotations, [outside])
        session.editor.undoManager.undo()
        XCTAssertTrue(session.editor.document.page(at: 0) === original)
        XCTAssertEqual(Set(original.annotations.map(ObjectIdentifier.init)), Set([inside, outside].map(ObjectIdentifier.init)))
    }

    func testImageToolMovesSelectedImage() throws {
        let session = session([EditFixture.quartz { context in
            context.draw(
                EditFixture.image(width: 10, height: 10, color: CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)),
                in: CGRect(x: 100, y: 100, width: 100, height: 100)
            )
        }])
        let tool = session.image

        gesture(tool, session, from: CGPoint(x: 150, y: 150), to: CGPoint(x: 250, y: 170))

        let page = try XCTUnwrap(session.editor.document.page(at: 0))
        let frame = try XCTUnwrap(session.content(of: page)?.images.first?.frame)
        XCTAssertEqual(frame.minX, 200, accuracy: 0.01)
        XCTAssertEqual(frame.minY, 120, accuracy: 0.01)
        XCTAssertTrue(tool.selected?.page === page)
        tool.delete()
        XCTAssertEqual(try session.content(of: XCTUnwrap(session.editor.document.page(at: 0)))?.images.count, 0)
    }

    func testImageToolInsertsChosenImageFittedIntoDraggedArea() throws {
        let session = session([EditFixture.quartz { _ in }])
        let tool = session.image
        tool
            .chooser = { _ in
                (EditFixture.image(width: 20, height: 10, color: CGColor(gray: 0.5, alpha: 1)), CGSize(width: 20, height: 10))
            }

        gesture(tool, session, from: CGPoint(x: 100, y: 100), to: CGPoint(x: 300, y: 300))

        let frame = try XCTUnwrap(session.content(of: XCTUnwrap(session.editor.document.page(at: 0)))?.images.first?.frame)
        XCTAssertEqual(frame.width, 200, accuracy: 0.01)
        XCTAssertEqual(frame.height, 100, accuracy: 0.01)
        XCTAssertEqual(frame.midY, 200, accuracy: 0.01)
    }

    func testTextToolEditsParagraphInPlace() throws {
        let session = session([EditFixture.text("Hello world", at: CGPoint(x: 100, y: 500))])
        let tool = session.text
        let host = FakeHost()
        session.editor.host = host

        tool.begin(hit(session, CGPoint(x: 110, y: 505)), editor: session.editor)
        let view = try XCTUnwrap(tool.textView)
        XCTAssertEqual(view.string, "Hello world")
        XCTAssertEqual(session.typing.font.pointSize, 24, accuracy: 0.1)
        view.setSelectedRange(NSRange(location: 6, length: 5))
        view.insertText("you", replacementRange: view.selectedRange())
        view.setSelectedRange(NSRange(location: 6, length: 3))
        session.apply(.bold(true))
        tool.deactivate(editor: session.editor)

        let page = try XCTUnwrap(session.editor.document.page(at: 0))
        XCTAssertEqual(page.string, "Hello you")
        let glyphs = try XCTUnwrap(session.content(of: page)?.glyphs)
        XCTAssertEqual(glyphs.first?.origin.x ?? 0, 100, accuracy: 0.5)
        XCTAssertEqual(glyphs.first?.origin.y ?? 0, 500, accuracy: 0.5)
        XCTAssertTrue(glyphs.last?.font.isBold ?? false)
        XCTAssertFalse(glyphs.first?.font.isBold ?? true)
        session.editor.undoManager.undo()
        XCTAssertEqual(session.editor.document.page(at: 0)?.string, "Hello world")
    }

    func testTextToolAddsTextWhereClicked() throws {
        let session = session([EditFixture.quartz { _ in }])
        let tool = session.text
        let host = FakeHost()
        session.editor.host = host

        tool.begin(hit(session, CGPoint(x: 200, y: 600)), editor: session.editor)
        tool.end(hit(session, CGPoint(x: 200, y: 600)), editor: session.editor)
        try XCTUnwrap(tool.textView).insertText("New text", replacementRange: NSRange(location: 0, length: 0))
        tool.begin(hit(session, CGPoint(x: 10, y: 10)), editor: session.editor)

        let page = try XCTUnwrap(session.editor.document.page(at: 0))
        XCTAssertEqual(page.string, "New text")
        XCTAssertEqual(session.content(of: page)?.glyphs.first?.font.name, "Helvetica")
        XCTAssertNil(tool.textView)
    }

    func testFindRedactBlacksOutEveryMatch() {
        let session = session([
            EditFixture.text("one secret", at: CGPoint(x: 72, y: 700)),
            EditFixture.text("secret two", at: CGPoint(x: 72, y: 700))
        ])
        let matches = FindRedact.matches("SECRET", in: session.editor.document)
        XCTAssertEqual(matches.keys.sorted(), [0, 1])

        XCTAssertEqual(FindRedact.redact(matches, style: .blackout, editor: session.editor), 2)

        XCTAssertEqual(session.editor.document.page(at: 0)?.string?.trimmingCharacters(in: .whitespaces), "one")
        XCTAssertEqual(session.editor.document.page(at: 1)?.string?.trimmingCharacters(in: .whitespaces), "two")
        session.editor.undoManager.undo()
        XCTAssertEqual(session.editor.document.page(at: 1)?.string, "secret two")
    }
}
