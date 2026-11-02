import AppKit
@testable import PDFEditor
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
    private func field(_ name: String, _ editor: DocumentEditor) throws -> Field {
        try FormsFixture.field(name, editor.doc)
    }

    private func saved(_ editor: DocumentEditor) throws -> (Doc, DocumentEditor) {
        let data = try editor.doc.saved()
        return try (Doc(data: data), FormsFixture.editor(data))
    }

    func testRadioGroupStateSurvivesSaveAndReopen() throws {
        let editor = try FormsFixture.editor(FormsFixture.form())
        let page = try XCTUnwrap(editor.doc.page(at: 0))
        let filler = editor.formFiller
        XCTAssertTrue(filler.handle(FormsFixture.hit(page, CGPoint(x: 137, y: 607)), editor: editor))
        XCTAssertTrue(filler.handle(FormsFixture.hit(page, CGPoint(x: 107, y: 657)), editor: editor))

        let (doc, back) = try saved(editor)
        XCTAssertEqual(try field("choice", back).string, "B")
        XCTAssertEqual(try field("choice", back).states, [false, true])
        XCTAssertEqual(try field("agree", back).string, "Yes")
        let parent = try FormsFixture.field("choice", doc)
        XCTAssertEqual(parent.dict["V"], .name("B"))
        XCTAssertEqual(parent.widgets.map(\.states), [["A", "Off"], ["B", "Off"]])
        XCTAssertEqual(parent.widgets.map(\.state), ["Off", "B"])
        XCTAssertEqual(parent.widgets.map { $0.dict["V"] }, [nil, nil])

        XCTAssertTrue(filler.handle(FormsFixture.hit(page, CGPoint(x: 107, y: 607)), editor: editor))
        let (_, again) = try saved(editor)
        XCTAssertEqual(try field("choice", again).states, [true, false])
        try again.formFiller.set(field("choice", again), to: "B", editor: again)
        let (_, third) = try saved(again)
        XCTAssertEqual(try field("choice", third).string, "B")
    }

    func testMultiSelectionSavesValueArrayAndReopens() throws {
        let editor = try FormsFixture.editor(ListFixture.form())
        let fruits = try field("fruits", editor)
        XCTAssertTrue(fruits.isMultiSelect)
        editor.formFiller.set(fruits, selection: [2, 0], editor: editor)
        XCTAssertEqual(fruits.selection, [0, 2])

        let (doc, back) = try saved(editor)
        XCTAssertEqual(try field("fruits", back).selection, [0, 2])
        let dict = try FormsFixture.field("fruits", doc).dict
        XCTAssertEqual(dict["V"], .array([.string(Data("Apple".utf8)), .string(Data("Cherry".utf8))]))
        XCTAssertEqual(dict["I"], .array([.int(0), .int(2)]))
        let appearance = try String(decoding: doc.store.decoded(doc.store.dict(dict["AP"])["N"]), as: UTF8.self)
        XCTAssertEqual(appearance.components(separatedBy: "0.6 0.757 0.855 rg").count - 1, 2, appearance)

        editor.undoManager.undo()
        XCTAssertEqual(try field("fruits", editor).selection, [])
        let (_, cleared) = try saved(editor)
        XCTAssertEqual(try field("fruits", cleared).selection, [])
    }
}
