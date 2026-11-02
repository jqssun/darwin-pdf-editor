import AppKit
@testable import PDFEditor
import PDFKit
import XCTest

@MainActor
final class AnnotateRichTextTests: XCTestCase {
    private var settings: AnnotateSettings!
    private var suite: String!

    override func setUp() async throws {
        suite = "rich-text-tests-\(UUID().uuidString)"
        settings = try AnnotateSettings(defaults: XCTUnwrap(UserDefaults(suiteName: suite)))
    }

    override func tearDown() async throws {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    func testCSSReadsShorthandFamilyListsColorsDecorationsAndAlignment() throws {
        var attrs: TextAttributes = try [.font: XCTUnwrap(NSFont(name: "Helvetica", size: 12))]
        RichText.apply(
            "font: italic bold 14pt 'Times New Roman',serif; color: rgb(255,0,0); text-decoration: underline line-through; text-align: center",
            to: &attrs
        )
        let font = try XCTUnwrap(attrs[.font] as? NSFont)
        XCTAssertEqual(font.familyName, "Times New Roman")
        XCTAssertEqual(font.pointSize, 14)
        XCTAssertEqual(font.fontDescriptor.symbolicTraits.intersection([.bold, .italic]), [.bold, .italic])
        XCTAssertTrue(try RGBA(XCTUnwrap(attrs[.foregroundColor] as? NSColor)).near(.red))
        XCTAssertTrue(RichText.flag(attrs[.underlineStyle]))
        XCTAssertTrue(RichText.flag(attrs[.strikethroughStyle]))
        XCTAssertEqual((attrs[.paragraphStyle] as? NSParagraphStyle)?.alignment, .center)

        RichText.apply(
            "font-family: Helvetica,sans-serif; font-size: 9.5pt; font-weight: normal; color: #0f0; text-decoration: none",
            to: &attrs
        )
        let plain = try XCTUnwrap(attrs[.font] as? NSFont)
        XCTAssertEqual(plain.familyName, "Helvetica")
        XCTAssertEqual(plain.pointSize, 9.5)
        XCTAssertFalse(plain.fontDescriptor.symbolicTraits.contains(.bold))
        XCTAssertTrue(plain.fontDescriptor.symbolicTraits.contains(.italic))
        XCTAssertTrue(try RGBA(XCTUnwrap(attrs[.foregroundColor] as? NSColor)).near(.green))
        XCTAssertFalse(RichText.flag(attrs[.underlineStyle]))
    }

    func testMixedFormattingRoundTripsThroughSavedRichTextAndAppearance() throws {
        let editor = try FormsFixture.editor(FormsFixture.blank())
        let page = try XCTUnwrap(editor.document.page(at: 0))
        let text = NSMutableAttributedString(string: "Plain Bold\nCentered (x) & <y>", attributes: settings[.text].attributes)
        text.restyle(NSRange(location: 6, length: 4)) { change(\.bold, true, $0) }
        text.restyle(NSRange(location: 11, length: 8)) { change(\.italic, true, change(\.underline, true, $0)) }
        text.restyle(NSRange(location: 20, length: 9)) { change(\.color, .black, change(\.strike, true, change(\.fontSize, 20, $0))) }
        text.restyle(NSRange(location: 11, length: 18)) { change(\.alignment, .center, $0) }
        let rect = FreeTextLayout.fit(text, typing: [:], topLeft: CGPoint(x: 20, y: 280), maxWidth: 260)
        try XCTUnwrap(TextBoxTool(settings: settings).commit(text, rect: rect, on: page, existing: nil, editor: editor))

        let data = try XCTUnwrap(editor.document.dataRepresentation())
        let raw = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(raw.contains("<p dir=\"ltr\" style=\"text-align:center\">"))
        XCTAssertTrue(raw.contains("font-weight:bold;font-style:normal;font-family:Helvetica;font-size:12.0pt\">Bold</span>"))
        XCTAssertTrue(raw.contains("&amp; &lt;y&gt;"))
        XCTAssertTrue(raw.contains("/DS (font-family: Helvetica; font-size: 12pt; color: #FF0000)"))

        let reloaded = try XCTUnwrap(FormsFixture.editor(data).document.page(at: 0)?.annotations.first)
        XCTAssertTrue(reloaded is StyledAnnotation)
        let back = reloaded.richText
        XCTAssertEqual(back.string, text.string)
        let traits = { (index: Int) in
            (back.attribute(.font, at: index, effectiveRange: nil) as? NSFont)?.fontDescriptor.symbolicTraits ?? []
        }
        XCTAssertFalse(traits(0).contains(.bold))
        XCTAssertTrue(traits(6).contains(.bold))
        XCTAssertTrue(traits(12).contains(.italic))
        XCTAssertTrue(RichText.flag(back.attribute(.underlineStyle, at: 12, effectiveRange: nil)))
        XCTAssertTrue(RichText.flag(back.attribute(.strikethroughStyle, at: 22, effectiveRange: nil)))
        XCTAssertEqual((back.attribute(.font, at: 22, effectiveRange: nil) as? NSFont)?.pointSize, 20)
        XCTAssertTrue(try RGBA(XCTUnwrap(back.attribute(.foregroundColor, at: 22, effectiveRange: nil) as? NSColor)).near(.black))
        XCTAssertTrue(try RGBA(XCTUnwrap(back.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor)).near(.red))
        XCTAssertEqual((back.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)?.alignment, .left)
        XCTAssertEqual((back.attribute(.paragraphStyle, at: 15, effectiveRange: nil) as? NSParagraphStyle)?.alignment, .center)

        let fonts = try appearanceFonts(data)
        XCTAssertTrue(fonts.contains { $0.hasSuffix("Helvetica-Bold") })
        XCTAssertTrue(fonts.contains { $0.hasSuffix("Helvetica-Oblique") })
    }

    private func change<Value>(_ key: WritableKeyPath<ToolParams, Value>, _ value: Value, _ attrs: TextAttributes) -> TextAttributes {
        let old = ToolParams(attrs, base: settings[.text])
        var next = old
        next[keyPath: key] = value
        return next.restyle(attrs, from: old)
    }

    private func appearanceFonts(_ data: Data) throws -> [String] {
        let reader = try PDFFileReader(data: data)
        let annotation = try XCTUnwrap(reader.objects.values.first { $0["Subtype"]?.name == "FreeText" && $0["AP"] != nil })
        let normal = reader.dict(reader.dict(annotation["AP"])["N"])
        var names: [String] = []
        var queue = [normal]
        while let next = queue.popLast() {
            let resources = reader.dict(next["Resources"])
            names += reader.dict(resources["Font"]).values.compactMap { reader.dict($0)["BaseFont"]?.name }
            queue += reader.dict(resources["XObject"]).values.map { reader.dict($0) }
        }
        return names
    }

    private func textView(_ host: FakeHost) -> NSTextView? {
        ((host.hosted.first?.view.subviews.first as? NSScrollView)?.documentView) as? NSTextView
    }

    private func hit(_ page: PDFPage, _ point: CGPoint) -> PageHit {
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
        return PageHit(page: page, index: 0, point: point, zoom: 1, event: event)
    }
}
