import AppKit
@testable import PDFEditor
import PDFKit
import SwiftUI
import XCTest

enum FormsFixture {
    static func form(tabs: String? = "/R") -> Data {
        let on = "q 0 g BT /ZaDb 12 Tf 2 3 Td (4) Tj ET Q"
        let off = "0 g 1 w Q"
        let fields = "[4 0 R 5 0 R 6 0 R 9 0 R 10 0 R 14 0 R 15 0 R 16 0 R]"
        return pdf([
            "<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields \(fields) /DA (/Helv 0 Tf 0 g) /DR << /Font << /Helv 11 0 R /ZaDb 17 0 R >> >> >> >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Annots [4 0 R 5 0 R 7 0 R 8 0 R 9 0 R 10 0 R 16 0 R 14 0 R 15 0 R]"
                + (tabs.map { " /Tabs \($0)" } ?? "") + " >>",
            "<< /Type /Annot /Subtype /Widget /FT /Tx /T (name) /Rect [100 700 300 720] /V (old) /DV (default) /DA (/Helv 12 Tf 0 g) /P 3 0 R /F 4 >>",
            "<< /Type /Annot /Subtype /Widget /FT /Btn /T (agree) /Rect [100 650 115 665] /V /Off /AS /Off /DV /Off /AP << /N << /Yes 12 0 R /Off 13 0 R >> >> /MK << /CA (4) >> /P 3 0 R /F 4 >>",
            "<< /FT /Btn /Ff 49152 /T (choice) /V /Off /DV /B /Kids [7 0 R 8 0 R] >>",
            "<< /Type /Annot /Subtype /Widget /Parent 6 0 R /Rect [100 600 115 615] /AS /Off /AP << /N << /A 12 0 R /Off 13 0 R >> >> /P 3 0 R /F 4 >>",
            "<< /Type /Annot /Subtype /Widget /Parent 6 0 R /Rect [130 600 145 615] /AS /Off /AP << /N << /B 12 0 R /Off 13 0 R >> >> /P 3 0 R /F 4 >>",
            "<< /Type /Annot /Subtype /Widget /FT /Ch /Ff 131072 /T (color) /Opt [(Red) (Green) (Blue)] /V (Red) /DV (Green) /DA (/Helv 10 Tf 0 g) /Rect [100 550 200 570] /P 3 0 R /F 4 >>",
            "<< /Type /Annot /Subtype /Widget /FT /Ch /T (fruits) /Opt [(Apple) (Banana) (Cherry)] /DA (/Helv 10 Tf 0 g) /Rect [100 450 200 530] /P 3 0 R /F 4 >>",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>",
            "<< /Type /XObject /Subtype /Form /BBox [0 0 15 15] /Resources << /Font << /ZaDb 17 0 R >> >> /Length \(on.utf8.count) >>\nstream\n\(on)\nendstream",
            "<< /Type /XObject /Subtype /Form /BBox [0 0 15 15] /Length \(off.utf8.count) >>\nstream\n\(off)\nendstream",
            "<< /Type /Annot /Subtype /Widget /FT /Tx /Ff 29360128 /MaxLen 5 /T (zip) /Rect [100 400 200 420] /DA (/Helv 12 Tf 0 g) /P 3 0 R /F 4 >>",
            "<< /Type /Annot /Subtype /Widget /FT /Tx /Ff 4096 /T (notes) /Rect [300 400 500 500] /DA (/Helv 0 Tf 0 g) /P 3 0 R /F 4 >>",
            "<< /Type /Annot /Subtype /Widget /FT /Sig /T (sig) /Rect [300 300 500 350] /Lock << /Type /SigFieldLock /Action /Include /Fields [(name)] >> /P 3 0 R /F 4 >>",
            "<< /Type /Font /Subtype /Type1 /BaseFont /ZapfDingbats >>"
        ])
    }

    static func pdf(_ objects: [String]) -> Data {
        var out = "%PDF-1.7\n"
        var offsets: [Int] = []
        for (index, object) in objects.enumerated() {
            offsets.append(out.utf8.count)
            out += "\(index + 1) 0 obj\n\(object)\nendobj\n"
        }
        let xref = out.utf8.count
        out += "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for offset in offsets {
            out += String(format: "%010d 00000 n \n", offset)
        }
        out += "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n"
        return Data(out.utf8)
    }

    static func blank(size: CGSize = CGSize(width: 300, height: 300), draw: (CGContext) -> Void = { _ in }) -> Data {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: size)
        let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
        context.beginPDFPage(nil)
        draw(context)
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }

    @MainActor
    static func editor(_ data: Data) throws -> DocumentEditor {
        let undo = UndoManager()
        undo.groupsByEvent = false
        return try DocumentEditor(document: XCTUnwrap(SourcedDocument(data: data)), undoManager: undo)
    }

    static func object(in data: Data, containing marker: String) -> String? {
        let text = String(decoding: data, as: UTF8.self)
        let regex = try! NSRegularExpression(pattern: "\\d+ 0 obj(.*?)endobj", options: .dotMatchesLineSeparators)
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
            .map { (text as NSString).substring(with: $0.range(at: 1)).replacingOccurrences(of: "\n", with: " ") }
            .first { $0.contains(marker) }
    }

    static func hit(_ page: PDFPage, _ point: CGPoint, index: Int = 0) -> PageHit {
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
        return PageHit(page: page, index: index, point: point, zoom: 1, event: event)
    }
}

final class FakeHost: NSView, PageHosting {
    private(set) var hosted: [(view: NSView, rect: CGRect, page: Int)] = []

    func host(_ view: NSView, over rect: CGRect, page: Int) {
        hosted.removeAll { $0.view === view }
        hosted.append((view, rect, page))
        addSubview(view)
        view.frame = rect
    }

    func unhost(_ view: NSView) {
        hosted.removeAll { $0.view === view }
        view.removeFromSuperview()
    }
}

@MainActor
final class FormsFieldTests: XCTestCase {
    private func field(_ name: String, _ editor: DocumentEditor) throws -> FormField {
        let widget = try XCTUnwrap(FormField.widgets(in: editor.document).first { $0.fieldName == name })
        return try XCTUnwrap(FormField(widget, in: editor.document))
    }

    private func reloaded(_ editor: DocumentEditor) throws -> (Data, DocumentEditor) {
        let data = try XCTUnwrap(editor.document.dataRepresentation())
        return try (data, FormsFixture.editor(data))
    }

    private var filler: FormFiller {
        FormFiller()
    }

    func testFieldKindsAreRecognized() throws {
        let editor = try FormsFixture.editor(FormsFixture.form())
        let kinds = Dictionary(FormField.all(in: editor.document).map { ($0.name, $0.kind) }, uniquingKeysWith: { a, _ in a })
        XCTAssertEqual(kinds["name"], .text)
        XCTAssertEqual(kinds["agree"], .checkbox)
        XCTAssertEqual(kinds["choice"], .radio)
        XCTAssertEqual(kinds["color"], .combo)
        XCTAssertEqual(kinds["fruits"], .list)
        XCTAssertEqual(kinds["sig"], .signature)
        XCTAssertEqual(try field("choice", editor).widgets.count, 2)
    }

    func testTextValueSurvivesSaveWithRegeneratedAppearance() throws {
        let editor = try FormsFixture.editor(FormsFixture.form())
        try filler.set(field("name", editor), to: "Jane Doe", editor: editor)

        let (data, back) = try reloaded(editor)
        XCTAssertEqual(try field("name", back).value, "Jane Doe")
        let raw = try XCTUnwrap(FormsFixture.object(in: data, containing: "/T (name)"))
        XCTAssertTrue(raw.contains("/V (Jane Doe)"), raw)
        XCTAssertTrue(raw.contains("/AP"), raw)
        XCTAssertTrue(raw.contains("/DA (/Helv 12 Tf 0 g)"), raw)
    }

    func testRadioGroupKeepsOneWidgetOnAndWritesStateNames() throws {
        let editor = try FormsFixture.editor(FormsFixture.form())
        let page = try XCTUnwrap(editor.document.page(at: 0))
        let filler = filler
        XCTAssertTrue(filler.handle(FormsFixture.hit(page, CGPoint(x: 107, y: 607)), editor: editor))
        XCTAssertTrue(filler.handle(FormsFixture.hit(page, CGPoint(x: 137, y: 607)), editor: editor))
        XCTAssertTrue(filler.handle(FormsFixture.hit(page, CGPoint(x: 137, y: 607)), editor: editor))

        let radio = try field("choice", editor)
        XCTAssertEqual(radio.value, "B")
        XCTAssertEqual(radio.states, [false, true])
        let data = try XCTUnwrap(editor.document.dataRepresentation())
        XCTAssertTrue(try XCTUnwrap(FormsFixture.object(in: data, containing: "/T (choice)")).contains("/V (B)"))
        XCTAssertTrue(try XCTUnwrap(FormsFixture.object(in: data, containing: "/Rect [ 130 600 145 615 ]")).contains("/AS /B"))
        XCTAssertTrue(try XCTUnwrap(FormsFixture.object(in: data, containing: "/Rect [ 100 600 115 615 ]")).contains("/AS /Off"))

        editor.undoManager.undo()
        XCTAssertEqual(try field("choice", editor).states, [true, false])
    }

    func testChoiceValuesRoundTripAndKeepOptions() throws {
        let editor = try FormsFixture.editor(FormsFixture.form())
        try filler.set(field("color", editor), to: "Blue", editor: editor)
        try filler.set(field("fruits", editor), to: "Banana", editor: editor)

        let (data, back) = try reloaded(editor)
        XCTAssertEqual(try field("color", back).value, "Blue")
        XCTAssertEqual(try field("fruits", back).value, "Banana")
        let list = try XCTUnwrap(FormsFixture.object(in: data, containing: "/T (fruits)"))
        XCTAssertTrue(list.contains("/I [ 1 ]"), list)
        XCTAssertTrue(list.contains("(Apple) (Banana) (Cherry)"), list)
    }

    func testClearFormResetsToDefaultsInOneUndoStep() throws {
        let editor = try FormsFixture.editor(FormsFixture.form())
        let filler = filler
        try filler.set(field("name", editor), to: "X", editor: editor)
        try filler.set(field("agree", editor), to: "Yes", editor: editor)
        try filler.set(field("choice", editor), to: "A", editor: editor)
        try filler.set(field("color", editor), to: "Blue", editor: editor)

        filler.reset(editor: editor)
        XCTAssertEqual(try field("name", editor).value, "default")
        XCTAssertEqual(try field("agree", editor).value, FormField.off)
        XCTAssertEqual(try field("choice", editor).value, "B")
        XCTAssertEqual(try field("color", editor).value, "Green")

        editor.undoManager.undo()
        XCTAssertEqual(try field("name", editor).value, "X")
        XCTAssertEqual(try field("agree", editor).value, "Yes")
        XCTAssertEqual(try field("choice", editor).value, "A")
        XCTAssertEqual(try field("color", editor).value, "Blue")
    }
}
