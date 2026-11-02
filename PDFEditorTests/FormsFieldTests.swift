import AppKit
@testable import PDFEditor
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
        return try DocumentEditor(doc: Doc(data: data), undoManager: undo)
    }

    @MainActor
    static func field(_ name: String, _ doc: Doc) throws -> Field {
        try XCTUnwrap(doc.fields.first { $0.name == name })
    }

    static func hit(_ page: Page, _ point: CGPoint, index: Int = 0) -> PageHit {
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

@MainActor
final class FormsFieldTests: XCTestCase {
    private func field(_ name: String, _ editor: DocumentEditor) throws -> Field {
        try FormsFixture.field(name, editor.doc)
    }

    private func reloaded(_ editor: DocumentEditor) throws -> (Doc, DocumentEditor) {
        let data = try editor.doc.saved()
        return try (Doc(data: data), FormsFixture.editor(data))
    }

    func testTextValueSurvivesSaveWithRegeneratedAppearance() throws {
        let editor = try FormsFixture.editor(FormsFixture.form())
        try editor.formFiller.set(field("name", editor), to: "Jane Doe", editor: editor)

        let (doc, back) = try reloaded(editor)
        XCTAssertEqual(try field("name", back).string, "Jane Doe")
        let name = try FormsFixture.field("name", doc)
        XCTAssertEqual(name.value, .text("Jane Doe"))
        XCTAssertNotNil(name.widgets.first?.appearance)
        XCTAssertEqual(name.defaultAppearance, "/Helv 12 Tf 0 g")
    }
}
