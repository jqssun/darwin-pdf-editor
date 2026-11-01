import AppKit
import CoreText
@testable import PDFEditor
import XCTest

@MainActor
final class ReaderModelTests: XCTestCase {
    func testRapidOpensAdoptOnlyTheLatestDocument() async throws {
        let urlA = try makePDF(name: "doc-a", pages: ["alpha", "alpha-two"])
        let dataA = try Data(contentsOf: urlA)
        let urlB = try makePDF(name: "doc-b", pages: ["beta"])
        defer {
            try? FileManager.default.removeItem(at: urlA.deletingLastPathComponent())
            try? FileManager.default.removeItem(at: urlB.deletingLastPathComponent())
        }
        let fileA = try XCTUnwrap(PDFFile(data: Data(contentsOf: urlA)))
        let fileB = try XCTUnwrap(PDFFile(data: Data(contentsOf: urlB)))
        let gate = AsyncGate()
        let model = ReaderModel(
            documentLoader: { data in
                if data == dataA {
                    await gate.wait()
                    return fileA
                }
                return fileB
            },
            textLoader: { _, _ in [] }
        )

        let openingA = try model.open(Data(contentsOf: urlA), name: urlA.deletingPathExtension().lastPathComponent)
        let openingB = try model.open(Data(contentsOf: urlB), name: urlB.deletingPathExtension().lastPathComponent)
        await openingB.value

        XCTAssertTrue(model.file === fileB)
        XCTAssertEqual(model.pageCount, 1)
        XCTAssertEqual(model.fileName, "doc-b")
        XCTAssertEqual(model.documentGeneration, 1)
        let generationAfterB = model.documentGeneration

        gate.resume()
        await openingA.value

        XCTAssertTrue(model.file === fileB)
        XCTAssertEqual(model.pageCount, 1)
        XCTAssertEqual(model.fileName, "doc-b")
        XCTAssertEqual(model.documentGeneration, generationAfterB)
        XCTAssertNil(model.lastError)
    }

    func testAdoptionDoesNotExtractTextOrReportIndexing() async throws {
        let url = try makePDF(name: "quiet", pages: ["hello world"])
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let file = try XCTUnwrap(PDFFile(data: Data(contentsOf: url)))
        let log = CallLog()
        let gate = AsyncGate()
        defer { gate.resume() }
        let model = ReaderModel(
            documentLoader: { _ in file },
            textLoader: { data, _ in
                log.add(data)
                await gate.wait()
                return ["hello world"]
            }
        )

        try await model.open(Data(contentsOf: url), name: url.deletingPathExtension().lastPathComponent).value
        let sawExtraction = await becameTrue(within: 0.4) { log.count > 0 }

        XCTAssertFalse(sawExtraction)
        XCTAssertEqual(log.count, 0)
        XCTAssertFalse(model.isIndexing)
        XCTAssertFalse(model.indexReady)
        XCTAssertFalse(model.statusLine.contains("Indexing"))
        XCTAssertTrue(model.file === file)
    }

    func testEmptyQueryDoesNotExtractText() async throws {
        let url = try makePDF(name: "blank-query", pages: ["hello world"])
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let file = try XCTUnwrap(PDFFile(data: Data(contentsOf: url)))
        let log = CallLog()
        let model = ReaderModel(
            documentLoader: { _ in file },
            textLoader: { data, _ in
                log.add(data)
                return ["hello world"]
            }
        )

        try await model.open(Data(contentsOf: url), name: url.deletingPathExtension().lastPathComponent).value
        model.query = "   \n"
        model.runSearch()
        let sawExtraction = await becameTrue(within: 0.4) { log.count > 0 }

        XCTAssertFalse(sawExtraction)
        XCTAssertEqual(log.count, 0)
        XCTAssertFalse(model.isIndexing)
        XCTAssertTrue(model.hits.isEmpty)
        XCTAssertFalse(model.statusLine.contains("Indexing"))
    }

    func testFirstNonEmptySearchIndexesAndLaterSearchesReuseIt() async throws {
        let url = try makePDF(name: "searchable", pages: ["hello world"])
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let file = try XCTUnwrap(PDFFile(data: Data(contentsOf: url)))
        let log = CallLog()
        let gate = AsyncGate()
        defer { gate.resume() }
        let model = ReaderModel(
            documentLoader: { _ in file },
            textLoader: { data, _ in
                log.add(data)
                await gate.wait()
                return ["hello world"]
            }
        )
        try await model.open(Data(contentsOf: url), name: url.deletingPathExtension().lastPathComponent).value
        XCTAssertEqual(log.count, 0)

        model.query = "hello"
        model.runSearch()

        XCTAssertTrue(model.isIndexing)
        XCTAssertFalse(model.indexReady)
        XCTAssertTrue(model.statusLine.contains("Indexing"))
        gate.resume()
        await waitUntil { model.indexReady && model.hits.map(\.page) == [0] }

        XCTAssertFalse(model.isIndexing)
        XCTAssertFalse(model.statusLine.contains("Indexing"))
        XCTAssertEqual(log.count, 1)
        let loadsAfterIndex = log.count

        model.query = "world"
        model.runSearch()
        await waitUntil { model.hits.map(\.page) == [0] }
        let reused = await becameTrue(within: 0.3) { log.count > loadsAfterIndex }

        XCTAssertFalse(reused)
        XCTAssertEqual(log.count, loadsAfterIndex)
        XCTAssertFalse(model.isIndexing)
    }

    func testStaleTextLoaderCannotMutateTheReplacementDocument() async throws {
        let urlA = try makePDF(name: "alpha-doc", pages: ["alpha-only-marker"])
        let dataA = try Data(contentsOf: urlA)
        let urlB = try makePDF(name: "beta-doc", pages: ["beta-only-marker"])
        let dataB = try Data(contentsOf: urlB)
        defer {
            try? FileManager.default.removeItem(at: urlA.deletingLastPathComponent())
            try? FileManager.default.removeItem(at: urlB.deletingLastPathComponent())
        }
        let fileA = try XCTUnwrap(PDFFile(data: Data(contentsOf: urlA)))
        let fileB = try XCTUnwrap(PDFFile(data: Data(contentsOf: urlB)))
        let log = CallLog()
        let gate = AsyncGate()
        defer { gate.resume() }
        let model = ReaderModel(
            documentLoader: { data in data == dataA ? fileA : fileB },
            textLoader: { data, _ in
                log.add(data)
                if data == dataA {
                    await gate.wait()
                }
                return data == dataA ? ["alpha-only-marker"] : ["beta-only-marker"]
            }
        )

        try await model.open(Data(contentsOf: urlA), name: urlA.deletingPathExtension().lastPathComponent).value
        model.query = "alpha-only-marker"
        model.runSearch()
        let startedA = await becameTrue(within: 1) { log.count(of: dataA) == 1 }
        XCTAssertTrue(startedA)

        try await model.open(Data(contentsOf: urlB), name: urlB.deletingPathExtension().lastPathComponent).value
        XCTAssertTrue(model.file === fileB)
        XCTAssertEqual(log.count(of: dataB), 0)
        XCTAssertFalse(model.isIndexing)
        XCTAssertFalse(model.indexReady)

        gate.resume()
        let staleApplied = await becameTrue(within: 0.4) { model.indexReady || !model.hits.isEmpty }
        XCTAssertFalse(staleApplied)
        XCTAssertFalse(model.indexReady)
        XCTAssertTrue(model.hits.isEmpty)
        XCTAssertTrue(model.file === fileB)
        XCTAssertEqual(model.documentGeneration, 2)

        model.query = "alpha-only-marker"
        model.runSearch()
        await waitUntil { model.indexReady && !model.isIndexing }
        XCTAssertTrue(model.hits.isEmpty)
        XCTAssertEqual(log.count(of: dataB), 1)
        XCTAssertEqual(log.count(of: dataA), 1)

        model.query = "beta-only-marker"
        model.runSearch()
        await waitUntil { model.hits.map(\.page) == [0] }
        XCTAssertEqual(log.count(of: dataB), 1)
    }

    func testProductionOpenDoesNotParseTextUntilSearch() async throws {
        let url = try makePDF(name: "production", pages: ["HelloProduction"])
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let model = ReaderModel()

        try await model.open(Data(contentsOf: url), name: url.deletingPathExtension().lastPathComponent).value

        XCTAssertEqual(model.pageCount, 1)
        XCTAssertFalse(model.isIndexing)
        XCTAssertFalse(model.indexReady)
        XCTAssertFalse(model.statusLine.contains("Indexing"))
        XCTAssertEqual(model.documentGeneration, 1)

        model.query = "HelloProduction"
        model.runSearch()
        XCTAssertTrue(model.isIndexing)
        await waitUntil { model.indexReady && model.hits.map(\.page) == [0] }
        XCTAssertFalse(model.isIndexing)
        XCTAssertFalse(model.statusLine.contains("Indexing"))
    }

    func testFailedOpenDoesNotReplaceTheCurrentDocument() async throws {
        let urlA = try makePDF(name: "kept", pages: ["keep me"])
        let dataA = try Data(contentsOf: urlA)
        defer { try? FileManager.default.removeItem(at: urlA.deletingLastPathComponent()) }
        let fileA = try XCTUnwrap(PDFFile(data: Data(contentsOf: urlA)))
        let log = CallLog()
        let model = ReaderModel(
            documentLoader: { data in
                data == dataA ? fileA : nil
            },
            textLoader: { data, _ in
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

    private func waitUntil(
        timeout: TimeInterval = 2,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ predicate: () -> Bool
    ) async {
        let matched = await becameTrue(within: timeout, predicate)
        if !matched {
            XCTFail("timed out waiting for condition", file: file, line: line)
        }
    }

    private func becameTrue(within seconds: TimeInterval, _ predicate: () -> Bool) async -> Bool {
        let deadline = ContinuousClock().now.advanced(by: .seconds(seconds))
        while ContinuousClock().now < deadline {
            if predicate() { return true }
            await Task.yield()
        }
        return predicate()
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

private final class AsyncGate: @unchecked Sendable {
    private let lock = NSLock()
    private var resumed = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        await withCheckedContinuation { continuation in
            lock.lock()
            if resumed {
                lock.unlock()
                continuation.resume()
                return
            }
            waiters.append(continuation)
            lock.unlock()
        }
    }

    func resume() {
        lock.lock()
        resumed = true
        let pending = waiters
        waiters.removeAll()
        lock.unlock()
        for waiter in pending {
            waiter.resume()
        }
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
