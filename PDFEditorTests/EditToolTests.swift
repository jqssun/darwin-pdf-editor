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

    private func images(_ session: EditSession, page index: Int = 0) throws -> [ContentImage] {
        try XCTUnwrap(session.content(of: XCTUnwrap(session.editor.document.page(at: index)))?.images)
    }

    private func assertFrame(_ actual: CGRect?, _ expected: CGRect, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual?.integral, expected, file: file, line: line)
    }
}
