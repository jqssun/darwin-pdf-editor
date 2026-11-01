import AppKit
import CoreText
@testable import PDFEditor
import XCTest

@MainActor
final class ReaderModelTests: XCTestCase {
    func testFailedOpenDoesNotReplaceTheCurrentDocument() async throws {
        let urlA = try makePDF(name: "kept", pages: ["keep me"])
        let dataA = try Data(contentsOf: urlA)
        defer { try? FileManager.default.removeItem(at: urlA.deletingLastPathComponent()) }
        let fileA = try XCTUnwrap(PDFFile(data: Data(contentsOf: urlA)))
        let log = CallLog()
        let model = ReaderModel(
            documentLoader: { data, _ in
                data == dataA ? fileA : nil
            },
            textLoader: { data, _, _ in
                log.add(data)
                return ["keep me"]
            }
        )

        try await model.open(Data(contentsOf: urlA), name: urlA.deletingPathExtension().lastPathComponent).value
        let generation = model.documentGeneration
        await model.open(Data("not a pdf".utf8), name: "missing").value

        XCTAssertTrue(model.file === fileA)
        XCTAssertEqual(model.documentGeneration, generation)
        XCTAssertEqual(model.lastError, "This file could not be opened as a PDF.")
        XCTAssertEqual(log.count, 0)
        XCTAssertFalse(model.isIndexing)
    }

    private func makePDF(name: String, pages: [String]) throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("pdf-editor-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("\(name).pdf")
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

private final class CallLog: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [Data] = []

    func add(_ data: Data) {
        lock.lock()
        items.append(data)
        lock.unlock()
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return items.count
    }

    func count(of data: Data) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return items.count(where: { $0 == data })
    }
}
