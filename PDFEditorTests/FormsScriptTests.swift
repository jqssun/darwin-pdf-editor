import AppKit
@testable import PDFEditor
import PDFKit
import XCTest

enum ScriptFixture {
    static func action(_ code: String) -> String {
        let escaped = code.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "(", with: "\\(")
            .replacingOccurrences(of: ")", with: "\\)")
        return "<< /S /JavaScript /JS (\(escaped)) >>"
    }

    static func text(_ name: String, y: Int, _ actions: [String: String] = [:], extra: String = "") -> String {
        let aa = actions.isEmpty ? "" : " /AA << " + actions.sorted { $0.key < $1.key }.map { "/\($0.key) \(action($0.value))" }
            .joined(separator: " ") + " >>"
        return "<< /Type /Annot /Subtype /Widget /FT /Tx /T (\(name)) /Rect [100 \(y) 300 \(y + 20)] /DA (/Helv 12 Tf 0 g) /P 3 0 R /F 4\(aa)\(extra) >>"
    }

    static func form(document: [String] = ["function twice(x) { return 2 * x; } var opened = event.name;"]) -> Data {
        let money = "AFNumber_Format(2, 0, 0, 0, \"$\", true);"
        var objects = [
            "<< /Type /Catalog /Pages 2 0 R /Names << /JavaScript 19 0 R >> /AcroForm << /Fields [4 0 R 5 0 R 6 0 R 7 0 R 8 0 R 9 0 R 10 0 R 11 0 R 12 0 R 13 0 R 14 0 R 16 0 R] /CO [12 0 R 6 0 R 7 0 R] /DA (/Helv 0 Tf 0 g) /DR << /Font << /Helv 15 0 R >> >> >> >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Annots [4 0 R 5 0 R 6 0 R 7 0 R 8 0 R 9 0 R 10 0 R 11 0 R 12 0 R 13 0 R 14 0 R 16 0 R] >>",
            text("qty", y: 740, ["K": "AFNumber_Keystroke(0, 0, 0, 0, \"\", true);"]),
            text("price", y: 710, ["K": "AFNumber_Keystroke(2, 0, 0, 0, \"$\", true);", "F": money]),
            text("total", y: 680, ["C": "AFSimple_Calculate(\"PRD\", [\"qty\", \"price\"]);", "F": money]),
            text("sum", y: 650, ["C": "AFSimple_Calculate(\"SUM\", \"qty, price\");"]),
            text("rate", y: 620, ["K": "AFPercent_Keystroke(1, 0);", "F": "AFPercent_Format(1, 0);"]),
            text("date", y: 590, ["K": "AFDate_KeystrokeEx(\"mm/dd/yyyy\");", "F": "AFDate_FormatEx(\"mm/dd/yyyy\");"]),
            text("age", y: 560, ["V": "AFRange_Validate(true, 0, true, 120);"]),
            text("code", y: 530, [
                "K": "lastKey = [event.name, event.type, event.target.name, event.value, event.change, event.selStart, event.selEnd, event.willCommit].join(\"|\"); event.change = event.change.toUpperCase();"
            ]),
            text("twice", y: 500, ["C": "event.value = twice(this.getField(\"total\").value);"]),
            text("note", y: 470, ["Fo": "focused = event.target.name;", "Bl": "blurred = event.target.name;"]),
            "<< /Type /Annot /Subtype /Widget /FT /Btn /Ff 65536 /T (go) /Rect [100 440 160 460] /P 3 0 R /F 4 /A \(action("this.getField(\"note\").value = \"pressed\";")) >>",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>",
            text("phone", y: 410, ["F": "AFSpecial_Format(2);", "K": "AFSpecial_Keystroke(2);"]),
            "<< /Type /XObject /Subtype /Form /BBox [0 0 15 15] /Length 0 >>\nstream\n\nendstream",
            "<< /Type /XObject /Subtype /Form /BBox [0 0 15 15] /Length 0 >>\nstream\n\nendstream"
        ]
        let names = document.enumerated().map { "(\(String(format: "%02d", $0.offset))) \(20 + $0.offset) 0 R" }.joined(separator: " ")
        objects.append("<< /Names [\(names)] >>")
        objects += document.map { action($0) }
        return FormsFixture.pdf(objects)
    }
}

@MainActor
final class FormsScriptTests: XCTestCase {
    private var alerts: [FormScripts.Alert] = []

    private func setUp(_ data: Data = ScriptFixture.form()) throws -> (DocumentEditor, FormFiller, FormScripts) {
        let editor = try FormsFixture.editor(data)
        let filler = try XCTUnwrap(editor.formFiller as? FormFiller)
        let scripts = try XCTUnwrap(filler.scripts)
        scripts.present = { [weak self] alert in
            self?.alerts.append(alert)
            return 1
        }
        return (editor, filler, scripts)
    }

    private func field(_ name: String, _ editor: DocumentEditor) throws -> FormField {
        let widget = try XCTUnwrap(FormField.widgets(in: editor.document).first { $0.fieldName == name })
        return try XCTUnwrap(FormField(widget, in: editor.document))
    }

    private func shown(_ name: String, _ editor: DocumentEditor) throws -> String? {
        try (field(name, editor).widgets.first as? FormWidget)?.shown?.text
    }

    private func eval(_ scripts: FormScripts, _ code: String) -> String {
        scripts.context.evaluateScript(code)?.toString() ?? ""
    }

    func testCalculationsAndFormatsFollowCommit() throws {
        let (editor, filler, _) = try setUp()
        try filler.set(field("qty", editor), to: "3", editor: editor)
        try filler.set(field("price", editor), to: "2.5", editor: editor)

        XCTAssertEqual(try field("price", editor).value, "2.5")
        XCTAssertEqual(try shown("price", editor), "$2.50")
        XCTAssertEqual(try field("total", editor).value, "7.5")
        XCTAssertEqual(try shown("total", editor), "$7.50")
        XCTAssertEqual(try field("sum", editor).value, "5.5")
        XCTAssertEqual(try field("twice", editor).value, "15")

        editor.undoManager.undo()
        XCTAssertEqual(try field("price", editor).value, "")
        XCTAssertEqual(try field("total", editor).value, "0")
        XCTAssertEqual(try shown("total", editor), "$0.00")
        XCTAssertNil(try shown("price", editor))
        editor.undoManager.redo()
        XCTAssertEqual(try field("total", editor).value, "7.5")
        XCTAssertEqual(try shown("total", editor), "$7.50")
    }

    func testKeystrokeRejectionAndChangeRewrite() throws {
        let (editor, _, scripts) = try setUp()
        let price = try XCTUnwrap(try scripts.keystrokes(field("price", editor)))
        XCTAssertEqual(price("12", NSRange(location: 2, length: 0), ".5")?.text, "12.5")
        XCTAssertNil(price("12", NSRange(location: 2, length: 0), "a"))
        XCTAssertNil(price("1.5", NSRange(location: 3, length: 0), "."))

        let code = try XCTUnwrap(try scripts.keystrokes(field("code", editor)))
        let result = code("ab", NSRange(location: 1, length: 1), "xy")
        XCTAssertEqual(result?.text, "aXY")
        XCTAssertEqual(result?.caret, 3)
        XCTAssertEqual(eval(scripts, "lastKey"), "Keystroke|Field|code|ab|xy|1|2|false")
        XCTAssertNil(try scripts.keystrokes(field("note", editor)))
    }

    func testRangeValidation() throws {
        let (editor, filler, _) = try setUp()
        try filler.set(field("age", editor), to: "150", editor: editor)
        XCTAssertEqual(try field("age", editor).value, "")
        XCTAssertEqual(alerts.last?.message, "Invalid value: must be greater than or equal to 0 and less than or equal to 120.")
        try filler.set(field("age", editor), to: "42", editor: editor)
        XCTAssertEqual(try field("age", editor).value, "42")
        XCTAssertEqual(alerts.count, 1)
    }

    func testRunawayScriptIsTerminated() throws {
        let start = Date()
        let data = ScriptFixture.form(document: ["while (true) {}", "function twice(x) { return 2 * x; }"])
        let (editor, filler, scripts) = try setUp(data)
        XCTAssertLessThan(Date().timeIntervalSince(start), 10)
        XCTAssertEqual(eval(scripts, "twice(2)"), "4")
        try filler.set(field("price", editor), to: "3", editor: editor)
        XCTAssertEqual(try shown("price", editor), "$3.00")
    }
}
