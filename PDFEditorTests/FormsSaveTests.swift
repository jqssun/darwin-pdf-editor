import AppKit
@testable import PDFEditor
import PDFKit
import XCTest

enum ListFixture {
    static func form() -> Data {
        FormsFixture.pdf([
            "<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [4 0 R 5 0 R] /DA (/Helv 0 Tf 0 g) /DR << /Font << /Helv 7 0 R >> >> >> >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Annots [4 0 R 6 0 R] >>",
            "<< /Type /Annot /Subtype /Widget /FT /Ch /Ff 2097152 /T (fruits) /Opt [(Apple) (Banana) (Cherry) (Date)] /DV [(Banana) (Date)] /DA (/Helv 10 Tf 0 g) /MK << /BG [1 1 1] /BC [0 0 0] >> /Rect [100 450 200 530] /P 3 0 R /F 4 >>",
            "<< /FT /Ch /Ff 2097152 /T (codes) /Opt [[(a) (Alpha)] [(b) (Beta)] [(c) (Gamma)]] /V [(a) (c)] /I [0 2] /DA (/Helv 10 Tf 0 g) /Kids [6 0 R] >>",
            "<< /Type /Annot /Subtype /Widget /Parent 5 0 R /Rect [300 450 400 530] /P 3 0 R /F 4 >>",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>"
        ])
    }
}

@MainActor
final class FormsSaveTests: XCTestCase {
    private func field(_ name: String, _ editor: DocumentEditor) throws -> FormField {
        let widget = try XCTUnwrap(FormField.widgets(in: editor.document).first { $0.fieldName == name })
        return try XCTUnwrap(FormField(widget, in: editor.document))
    }

    private func editor(_ data: Data) throws -> DocumentEditor {
        let undo = UndoManager()
        undo.groupsByEvent = false
        return try DocumentEditor(document: XCTUnwrap(SourcedDocument(data: data)), undoManager: undo)
    }

    private func saved(_ editor: DocumentEditor) throws -> (Data, DocumentEditor) {
        let data = try XCTUnwrap(editor.document.fileData)
        return try (data, self.editor(data))
    }

    private func object(_ data: Data, containing marker: String) throws -> [String: PDFValue] {
        let reader = try PDFFileReader(data: data)
        return try XCTUnwrap(reader.objects.values.compactMap(\.dict).first { dict in
            dict.values.contains { reader.resolve($0).text == marker }
        })
    }

    func testRadioGroupStateSurvivesSaveAndReopen() throws {
        let editor = try editor(FormsFixture.form())
        let page = try XCTUnwrap(editor.document.page(at: 0))
        let filler = FormFiller()
        XCTAssertTrue(filler.handle(FormsFixture.hit(page, CGPoint(x: 137, y: 607)), editor: editor))
        XCTAssertTrue(filler.handle(FormsFixture.hit(page, CGPoint(x: 107, y: 657)), editor: editor))

        let (data, back) = try saved(editor)
        XCTAssertEqual(try field("choice", back).value, "B")
        XCTAssertEqual(try field("choice", back).states, [false, true])
        XCTAssertEqual(try field("agree", back).value, "Yes")
        let reader = try PDFFileReader(data: data)
        let parent = try object(data, containing: "choice")
        XCTAssertEqual(parent["V"], .name("B"))
        let kids = try XCTUnwrap(reader.resolve(parent["Kids"]).array).map { reader.dict($0) }
        XCTAssertEqual(kids.map { reader.dict(reader.dict($0["AP"])["N"]).keys.sorted() }, [["A", "Off"], ["B", "Off"]])
        XCTAssertEqual(kids.map { $0["AS"] }, [.name("Off"), .name("B")])
        XCTAssertEqual(kids.map { $0["V"] }, [nil, nil])

        XCTAssertTrue(filler.handle(FormsFixture.hit(page, CGPoint(x: 107, y: 607)), editor: editor))
        let (_, again) = try saved(editor)
        XCTAssertEqual(try field("choice", again).states, [true, false])
        try filler.set(field("choice", again), to: "B", editor: again)
        let (_, third) = try saved(again)
        XCTAssertEqual(try field("choice", third).value, "B")
    }

    func testMultiSelectionSavesValueArrayAndReopens() throws {
        let editor = try editor(ListFixture.form())
        let filler = FormFiller()
        let fruits = try field("fruits", editor)
        XCTAssertTrue(fruits.isMultiSelect)
        filler.set(fruits, selection: [2, 0], editor: editor)
        XCTAssertEqual(fruits.selection, [0, 2])

        let (data, back) = try saved(editor)
        XCTAssertEqual(try field("fruits", back).selection, [0, 2])
        let dict = try object(data, containing: "fruits")
        XCTAssertEqual(dict["V"], .array([.string(Data("Apple".utf8)), .string(Data("Cherry".utf8))]))
        XCTAssertEqual(dict["I"], .array([.int(0), .int(2)]))
        let reader = try PDFFileReader(data: data)
        let appearance = try String(decoding: reader.decoded(reader.dict(dict["AP"])["N"]), as: UTF8.self)
        XCTAssertEqual(appearance.components(separatedBy: "0.6 0.757 0.855 sc").count - 1, 2, appearance)

        editor.undoManager.undo()
        XCTAssertEqual(try field("fruits", editor).selection, [])
        let (_, cleared) = try saved(editor)
        XCTAssertEqual(try field("fruits", cleared).selection, [])
    }
}
