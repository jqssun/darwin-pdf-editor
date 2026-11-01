@testable import PDFEditor
import PDFKit
import XCTest

final class EditEncryptionTests: XCTestCase {
    func testReaderDecryptsWithUserOrOwnerPassword() throws {
        let source = try XCTUnwrap(PDFDocument(data: EditFixture.text("secret", at: CGPoint(x: 72, y: 700))))
        let data = try XCTUnwrap(source.dataRepresentation(options: [
            PDFDocumentWriteOption.ownerPasswordOption: "o",
            PDFDocumentWriteOption.userPasswordOption: "u"
        ]))
        for password in ["u", "o"] {
            let reader = try PDFFileReader(data: data, password: password)
            let content = try PageContent(reader: reader, page: XCTUnwrap(reader.pages.first))
            XCTAssertEqual(content.glyphs.map(\.text).joined(), "secret")
        }
        XCTAssertThrowsError(try PDFFileReader(data: data, password: "wrong"))
        XCTAssertEqual(PDFFile(data: data)?.isLocked, true)
        XCTAssertEqual(PDFFile(data: data, password: "u")?.isLocked, false)
    }
}
