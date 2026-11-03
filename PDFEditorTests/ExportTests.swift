import AppKit
import ImageIO
@testable import PDFEditor
import PDFKit
import XCTest

@MainActor
final class ExportTests: XCTestCase {
    func testProtectionEncryptsDocument() throws {
        let allowed: CGPDFAccessPermissions = [.allowsLowQualityPrinting, .allowsHighQualityPrinting, .allowsContentAccessibility]
        let locked = try Exporter.protected(
            makePDF(pages: ["alpha", "beta"]),
            .password(user: "secret", owner: "owner", permissions: allowed)
        )

        let document = try XCTUnwrap(PDFDocument(data: locked))
        XCTAssertTrue(document.isEncrypted)
        XCTAssertTrue(document.isLocked)
        XCTAssertFalse(document.unlock(withPassword: "wrong"))
        XCTAssertTrue(document.unlock(withPassword: "secret"))
        XCTAssertEqual(document.pageCount, 2)
        XCTAssertTrue(document.allowsPrinting)
        XCTAssertFalse(document.allowsCopying)
        XCTAssertFalse(document.allowsCommenting)
        XCTAssertEqual(try Doc(data: locked, password: "secret").permissions, allowed)
    }

    private func makePDF(pages: [String], size: CGSize = CGSize(width: 240, height: 240)) -> Data {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: size)
        let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
        for text in pages {
            context.beginPDFPage(nil)
            let line = CTLineCreateWithAttributedString(NSAttributedString(
                string: text,
                attributes: [.font: NSFont(name: "Helvetica", size: 18)!]
            ))
            context.textPosition = CGPoint(x: 20, y: 120)
            CTLineDraw(line, context)
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }
}
