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
        let document = try XCTUnwrap(PDFDocument(data: makePDF(pages: [""], size: CGSize(width: 100, height: 200))))
        try XCTUnwrap(document.page(at: 0)).rotation = 90

        let size = try Exporter.pixelSize(of: XCTUnwrap(document.page(at: 0)))
        XCTAssertEqual(size.width, 834)
        XCTAssertEqual(size.height, 417)
    }

    func testReduceKeepsNothingWhenNotSmaller() throws {
        let data = try XCTUnwrap(PDFDocument(data: makePDF(pages: ["alpha"]))?.dataRepresentation())

        XCTAssertNil(FileSizeReducer.reduce(data, to: .lossless))
    }

    func testSetPasswordEncryptsDocument() throws {
        let locked = try XCTUnwrap(Exporter.encrypted(makePDF(pages: ["alpha", "beta"]), password: "secret"))

        let document = try XCTUnwrap(PDFDocument(data: locked))
        XCTAssertTrue(document.isEncrypted)
        XCTAssertTrue(document.isLocked)
        XCTAssertFalse(document.unlock(withPassword: "wrong"))
        XCTAssertTrue(document.unlock(withPassword: "secret"))
        XCTAssertEqual(document.pageCount, 2)
    }

    func testMergeConcatenatesPagesInOrder() throws {
        let first = try XCTUnwrap(PDFDocument(data: makePDF(pages: ["a1", "a2"])))
        let second = try XCTUnwrap(PDFDocument(data: makePDF(pages: ["b1", "b2", "b3"])))

        let merged = try XCTUnwrap(PDFDocument(data: XCTUnwrap(Exporter.merged([first, second]))))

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

    private func render(_ page: PDFPage) throws -> CGImage {
        let size = page.displaySize
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: Int(size.width),
            height: Int(size.height),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(.white)
        context.fill(CGRect(origin: .zero, size: size))
        page.draw(with: .cropBox, to: context)
        return try XCTUnwrap(context.makeImage())
    }

    private func rgb(of image: CGImage, at point: CGPoint) throws -> (red: Int, green: Int, blue: Int) {
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: image.width,
            height: image.height,
            bitsPerComponent: 8,
            bytesPerRow: image.width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let bytes = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        let offset = Int(point.y) * image.width * 4 + Int(point.x) * 4
        return (Int(bytes[offset]), Int(bytes[offset + 1]), Int(bytes[offset + 2]))
    }
}
