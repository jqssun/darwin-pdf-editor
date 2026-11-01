import AppKit
import CoreText
@testable import PDFEditor
import XCTest

final class PDFTextTests: XCTestCase {
    func testScannedPagesWithoutTextExtractAsEmptyStrings() throws {
        let url = try makePDF(pages: ["", "", ""])
        defer { try? FileManager.default.removeItem(at: url) }

        let pages = try PDFText.pages(of: Data(contentsOf: url)) { false }

        XCTAssertEqual(normalized(pages), ["", "", ""])
    }

    private func normalized(_ pages: [String]) -> [String] {
        pages.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    private func makePDF(pages: [String]) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("pdf-text-\(UUID().uuidString).pdf")
        var box = CGRect(x: 0, y: 0, width: 240, height: 240)
        let consumer = try XCTUnwrap(CGDataConsumer(url: url as CFURL))
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &box, nil))
        let font = NSFont(name: "Helvetica", size: 18) ?? NSFont.systemFont(ofSize: 18)
        for text in pages {
            context.beginPDFPage(nil)
            if !text.isEmpty {
                let line = CTLineCreateWithAttributedString(NSAttributedString(
                    string: text,
                    attributes: [
                        .font: font,
                        .foregroundColor: NSColor.black
                    ]
                ))
                context.textPosition = CGPoint(x: 36, y: 120)
                CTLineDraw(line, context)
            }
            context.endPDFPage()
        }
        context.closePDF()
        return url
    }
}
