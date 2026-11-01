@testable import PDFEditor
import PDFKit
import XCTest

enum XFAFixture {
    static let template = """
    <template xmlns="http://www.xfa.org/schema/xfa-template/3.3/"><subform name="form1"><subform name="Page1">\
    <field name="Name"><ui><textEdit/></ui></field>\
    <field name="Amount"><ui><numericEdit/></ui></field>\
    <field name="Agree"><ui><checkButton/></ui><items><integer>1</integer><integer>0</integer></items></field>\
    <exclGroup name="Choice"><field name="A"><ui><checkButton shape="round"/></ui><items><text>apple</text></items></field>\
    <field name="B"><ui><checkButton shape="round"/></ui><items><text>banana</text></items></field></exclGroup>\
    <field name="Many"><ui><choiceList open="multiSelect"/></ui><items><text>x</text><text>y</text><text>z</text></items></field>\
    </subform><subform><field name="Loose"><ui><textEdit/></ui></field></subform>\
    <field name="Skip"><bind match="none"/><ui><textEdit/></ui></field></subform></template>
    """

    static func datasets(name: String, agree: String, choice: String) -> String {
        "<xfa:datasets xmlns:xfa=\"http://www.xfa.org/schema/xfa-data/1.0/\"><xfa:data><form1><Page1>"
            + "<Name>\(name)</Name><Amount>1</Amount><Agree>\(agree)</Agree><Choice>\(choice)</Choice></Page1></form1></xfa:data></xfa:datasets>"
    }

    static func config(_ render: String) -> String {
        "<config xmlns=\"http://www.xfa.org/schema/xci/3.0/\"><acrobat><acrobat7><dynamicRender>\(render)</dynamicRender></acrobat7></acrobat></config>"
    }

    static func form(
        render: String = "forbidden",
        datasets: Bool = true,
        name: String = "old",
        agree: String = "0",
        choice: String = ""
    ) -> Data {
        let on = "q 0 g BT /ZaDb 12 Tf 2 3 Td (4) Tj ET Q"
        let packets = "(config) 18 0 R (template) 19 0 R" + (datasets ? " (datasets) 20 0 R" : "")
        let widget = "/Type /Annot /Subtype /Widget /P 3 0 R /DA (/Helv 10 Tf 0 g)"
        return FormsFixture.pdf([
            "<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [4 0 R] /XFA [\(packets)] /DR << /Font << /Helv 21 0 R /ZaDb 22 0 R >> >> >> >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Annots [6 0 R 7 0 R 8 0 R 10 0 R 11 0 R 12 0 R 14 0 R] >>",
            "<< /T (form1[0]) /Kids [5 0 R 13 0 R] >>",
            "<< /T (Page1[0]) /Parent 4 0 R /Kids [6 0 R 7 0 R 8 0 R 9 0 R 12 0 R] >>",
            "<< \(widget) /FT /Tx /T (Name[0]) /Parent 5 0 R /V (old) /Rect [100 700 300 720] >>",
            "<< \(widget) /FT /Tx /T (Amount[0]) /Parent 5 0 R /Rect [100 660 300 680] >>",
            "<< \(widget) /FT /Btn /T (Agree[0]) /Parent 5 0 R /V /Off /AS /Off /AP << /N << /1 15 0 R /Off 16 0 R >> >> /Rect [100 620 115 635] >>",
            "<< /FT /Btn /Ff 49152 /T (Choice[0]) /Parent 5 0 R /V /Off /Kids [10 0 R 11 0 R] >>",
            "<< \(widget) /Parent 9 0 R /AS /Off /AP << /N << /1 15 0 R /Off 16 0 R >> >> /Rect [100 580 115 595] >>",
            "<< \(widget) /Parent 9 0 R /AS /Off /AP << /N << /2 15 0 R /Off 16 0 R >> >> /Rect [130 580 145 595] >>",
            "<< \(widget) /FT /Ch /Ff 2097152 /T (Many[0]) /Parent 5 0 R /Opt [(x) (y) (z)] /Rect [100 480 200 560] >>",
            "<< /T (#subform[0]) /Parent 4 0 R /Kids [14 0 R] >>",
            "<< \(widget) /FT /Tx /T (Loose[0]) /Parent 13 0 R /Rect [100 440 300 460] >>",
            "<< /Type /XObject /Subtype /Form /BBox [0 0 15 15] /Resources << /Font << /ZaDb 22 0 R >> >> /Length \(on.utf8.count) >>\nstream\n\(on)\nendstream",
            "<< /Type /XObject /Subtype /Form /BBox [0 0 15 15] /Length 0 >>\nstream\n\nendstream",
            "null",
            stream(config(render)),
            stream(template),
            stream(Self.datasets(name: name, agree: agree, choice: choice)),
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>",
            "<< /Type /Font /Subtype /Type1 /BaseFont /ZapfDingbats >>"
        ])
    }

    private static func stream(_ text: String) -> String {
        "<< /Length \(text.utf8.count) >>\nstream\n\(text)\nendstream"
    }
}

@MainActor
final class FormsXFATests: XCTestCase {
    private func editor(_ data: Data) throws -> DocumentEditor {
        try DocumentEditor(document: XCTUnwrap(SourcedDocument(data: data)), undoManager: UndoManager())
    }

    private func field(_ name: String, _ editor: DocumentEditor) throws -> FormField {
        let widget = try XCTUnwrap(FormField.widgets(in: editor.document).first { $0.fieldName == name })
        return try XCTUnwrap(FormField(widget, in: editor.document))
    }

    private func data(_ file: Data) throws -> XMLElement {
        let reader = try PDFFileReader(data: file)
        let xfa = try XCTUnwrap(reader.resolve(reader.dict(reader.dict(reader.trailer["Root"])["AcroForm"])["XFA"]).array)
        let packet = try reader.decoded(xfa[5])
        return try XCTUnwrap(XMLDocument(data: packet).rootElement()?.elements(
            forLocalName: "data",
            uri: "http://www.xfa.org/schema/xfa-data/1.0/"
        ).first)
    }

    private func value(_ root: XMLElement, _ path: String) -> String? {
        try? root.nodes(forXPath: path).first?.stringValue
    }

    func testHybridFormWritesAcroFormValuesIntoDatasets() throws {
        let editor = try editor(XFAFixture.form())
        let filler = FormFiller()
        try filler.set(field("form1[0].Page1[0].Name[0]", editor), to: "Jane", editor: editor)
        try filler.set(field("form1[0].Page1[0].Amount[0]", editor), to: " 12.50 ", editor: editor)
        try filler.set(field("form1[0].Page1[0].Agree[0]", editor), to: "1", editor: editor)
        try filler.set(field("form1[0].Page1[0].Choice[0]", editor), to: "2", editor: editor)
        try filler.set(field("form1[0].Page1[0].Many[0]", editor), selection: [0, 2], editor: editor)
        try filler.set(field("form1[0].#subform[0].Loose[0]", editor), to: "free", editor: editor)

        let saved = try XCTUnwrap(editor.document.fileData)
        let root = try data(saved)
        XCTAssertEqual(value(root, "form1/Page1/Name"), "Jane")
        XCTAssertEqual(value(root, "form1/Page1/Amount"), "12.5")
        XCTAssertEqual(value(root, "form1/Page1/Agree"), "1")
        XCTAssertEqual(value(root, "form1/Page1/Choice"), "banana")
        XCTAssertEqual(try root.nodes(forXPath: "form1/Page1/Many/value").map(\.stringValue), ["x", "z"])
        XCTAssertEqual(value(root, "form1/Loose"), "free")
        XCTAssertTrue(try root.nodes(forXPath: ".//Skip").isEmpty)

        let back = try self.editor(saved)
        XCTAssertEqual(try field("form1[0].Page1[0].Choice[0]", back).value, "2")
        try FormFiller().set(field("form1[0].Page1[0].Agree[0]", back), to: FormField.off, editor: back)
        XCTAssertEqual(try value(data(XCTUnwrap(back.document.fileData)), "form1/Page1/Agree"), "0")
    }

    func testDynamicFormKeepsDatasetsAndWarns() throws {
        let editor = try editor(XFAFixture.form(render: "required"))
        try FormFiller().set(field("form1[0].Page1[0].Name[0]", editor), to: "Jane", editor: editor)
        XCTAssertEqual(try value(data(XCTUnwrap(editor.document.fileData)), "form1/Page1/Name"), "old")
        XCTAssertEqual(XFAForm.open(editor.document).notice, .dynamic)
    }
}
