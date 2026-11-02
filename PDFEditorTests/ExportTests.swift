import AppKit
import ImageIO
@testable import PDFEditor
import PDFKit
import XCTest

@MainActor
final class ExportTests: XCTestCase {
    func testTextExportWritesPagesJoinedByBlankLinesInUTF8() throws {
        let url = try temp("out.txt")
        try Exporter.write(makePDF(pages: ["alpha", "beta"]), as: .text, to: url)

        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertEqual(text, "alpha\r\n\r\nbeta\r\n\r\n")
    }

    func testTextExportRefusesDocumentWithoutText() throws {
        XCTAssertThrowsError(try Exporter.write(makePDF(pages: [""]), as: .text, to: temp("blank.txt")))
    }

    func testRotatedPageImageSwapsAxes() throws {
        let page = try XCTUnwrap(Doc(data: makePDF(pages: [""], size: CGSize(width: 100, height: 200))).page(at: 0))
        page.setRotation(90)

        let size = PageDrawing.pixels(of: page, scale: Exporter.dpi / 72)
        XCTAssertEqual(size.width, 834)
        XCTAssertEqual(size.height, 417)
    }

    func testReduceKeepsNothingWhenNotSmaller() throws {
        let data = try XCTUnwrap(PDFDocument(data: makePDF(pages: ["alpha"]))?.dataRepresentation())

        XCTAssertNil(FileSizeReducer.reduce(data, to: .lossless))
    }

    func testSetPasswordEncryptsDocument() throws {
        let locked = try Exporter.encrypted(makePDF(pages: ["alpha", "beta"]), password: "secret")

        let document = try XCTUnwrap(PDFDocument(data: locked))
        XCTAssertTrue(document.isEncrypted)
        XCTAssertTrue(document.isLocked)
        XCTAssertFalse(document.unlock(withPassword: "wrong"))
        XCTAssertTrue(document.unlock(withPassword: "secret"))
        XCTAssertEqual(document.pageCount, 2)
    }

    func testMergeConcatenatesPagesInOrder() throws {
        let sources: [(data: Data, password: String)] = [(makePDF(pages: ["a1", "a2"]), ""), (makePDF(pages: ["b1", "b2", "b3"]), "")]

        let merged = try XCTUnwrap(PDFDocument(data: Exporter.merged(sources)))

        XCTAssertEqual(merged.pageCount, 5)
        XCTAssertEqual((0 ..< 5).map { merged.page(at: $0)?.string }, ["a1", "a2", "b1", "b2", "b3"])
        XCTAssertEqual(Exporter.mergedName("Report"), "Report (Merged).pdf")
    }

    private func temp(_ name: String) throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "export-\(name)-\(UUID().uuidString)",
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory.appendingPathComponent(name)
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
