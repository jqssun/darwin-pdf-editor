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

    func testCancellationBeforeOpenReturnsNoPageText() throws {
        let url = try makePDF(pages: ["alpha", "beta", "gamma", "delta"])
        defer { try? FileManager.default.removeItem(at: url) }

        let pages = try PDFText.pages(of: Data(contentsOf: url)) { true }

        XCTAssertEqual(pages, [])
    }

    func testCancellationAfterTheSecondPageOmitsLaterPages() throws {
        let url = try makePDF(pages: ["alpha", "beta", "gamma", "delta"])
        defer { try? FileManager.default.removeItem(at: url) }
        let calls = CallCount()

        let pages = try PDFText.pages(of: Data(contentsOf: url)) {
            calls.next() > 2
        }

        XCTAssertEqual(normalized(pages), ["alpha", "beta"])
        XCTAssertEqual(calls.current, 3)
        XCTAssertFalse(pages.joined().localizedStandardContains("gamma"))
        XCTAssertFalse(pages.joined().localizedStandardContains("delta"))
    }

    private final class CallCount: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0

        func next() -> Int {
            lock.lock()
            defer { lock.unlock() }
            value += 1
            return value
        }

        var current: Int {
            lock.lock()
            defer { lock.unlock() }
            return value
        }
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
