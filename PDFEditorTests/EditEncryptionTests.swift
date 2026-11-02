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
            let doc = try Doc(data: data, password: password)
            let content = try PageContent(page: XCTUnwrap(doc.page(at: 0)))
            XCTAssertEqual(content.glyphs.map(\.text).joined(), "secret")
        }
        XCTAssertThrowsError(try PDFFileReader(data: data, password: "wrong"))
        XCTAssertEqual(PDFFile(data: data)?.isLocked, true)
        XCTAssertEqual(PDFFile(data: data, password: "u")?.isLocked, false)
    }
}
