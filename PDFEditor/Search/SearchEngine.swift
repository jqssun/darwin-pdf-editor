import Foundation
import PDFKit

struct SearchHit {
    let page: Int
    let rects: [CGRect]
    let snippet: AttributedString

    var bounds: CGRect {
        rects.reduce(.null) { $0.union($1) }
    }
}

enum SearchEngine {
    static func hits(in data: Data, password: String, terms: [String], texts: PageTexts) -> AsyncStream<[SearchHit]> {
        AsyncStream { sink in
            let job = _Job(data: data, password: password, terms: terms, texts: texts, sink: sink)
            sink.onTermination = { _ in job.cancel() }
            DispatchQueue.global(qos: .userInitiated).async(execute: job.run)
        }
    }
}

final class PageTexts: Sendable {
    private let texts = _Locked([Int: String]())

    func text(_ index: Int, _ read: () -> String?) -> String {
        if let text = texts.withLock({ $0[index] }) { return text }
        let text = read() ?? ""
        texts.withLock { $0[index] = text }
        return text
    }
}

private final class _Job: Sendable {
    private struct State {
        var next = 0
        var done: [Int: [SearchHit]] = [:]
        var emitted = 0
        var ready: [SearchHit] = []
        var sent: TimeInterval?
        var cancelled = false
    }

    private static let chunk = 4
    private static let renew = 32
    private static let interval: TimeInterval = 0.2

    private let data: Data
    private let password: String
    private let terms: [String]
    private let texts: PageTexts
    private let sink: AsyncStream<[SearchHit]>.Continuation
    private let state = _Locked(State())

    init(data: Data, password: String, terms: [String], texts: PageTexts, sink: AsyncStream<[SearchHit]>.Continuation) {
        self.data = data
        self.password = password
        self.terms = terms
        self.texts = texts
        self.sink = sink
    }

    func cancel() {
        state.withLock { $0.cancelled = true }
    }

    func run() {
        let count = _open()?.pageCount ?? 0
        let chunks = (count + Self.chunk - 1) / Self.chunk
        DispatchQueue.concurrentPerform(iterations: ProcessInfo.processInfo.activeProcessorCount) { _ in
            _work(count: count, chunks: chunks)
        }
        state.withLock { [sink] state in
            if !state.ready.isEmpty { sink.yield(state.ready) }
        }
        sink.finish()
    }

    private func _open() -> PDFDocument? {
        let doc = PDFDocument(data: data)
        doc?.unlock(withPassword: password)
        return doc
    }

    private func _work(count: Int, chunks: Int) {
        var doc: PDFDocument?
        var used = 0
        let page = { (index: Int) -> PDFPage? in
            if doc == nil || used >= Self.renew {
                doc = self._open()
                used = 0
            }
            used += 1
            return doc?.page(at: index)
        }
        while let chunk = _take(chunks) {
            let pages = chunk * Self.chunk ..< min(count, (chunk + 1) * Self.chunk)
            _done(chunk, pages.flatMap { index in autoreleasepool { _find(at: index, page: page) } })
        }
    }

    private func _take(_ chunks: Int) -> Int? {
        state.withLock { state in
            guard !state.cancelled, state.next < chunks else { return nil }
            defer { state.next += 1 }
            return state.next
        }
    }

    private func _find(at index: Int, page: (Int) -> PDFPage?) -> [SearchHit] {
        var loaded: PDFPage?
        let text = texts.text(index) {
            loaded = page(index)
            return loaded?.string
        } as NSString
        let ranges = terms.flatMap { text.ranges(of: $0) }.sorted { $0.location < $1.location }
        guard !ranges.isEmpty, let found = loaded ?? page(index) else { return [] }
        return ranges.compactMap { range in
            found.selection(for: range).map { SearchHit(page: index, rects: $0.lineRects(at: index), snippet: text.snippet(range)) }
        }
    }

    private func _done(_ chunk: Int, _ hits: [SearchHit]) {
        let now = ProcessInfo.processInfo.systemUptime
        state.withLock { [sink] state in
            state.done[chunk] = hits
            while let next = state.done.removeValue(forKey: state.emitted) {
                state.ready += next
                state.emitted += 1
            }
            guard !state.ready.isEmpty, state.sent.map({ now - $0 >= Self.interval }) ?? true else { return }
            sink.yield(state.ready)
            state.ready = []
            state.sent = now
        }
    }
}

private final class _Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) {
        self.value = value
    }

    func withLock<Result>(_ body: (inout Value) -> Result) -> Result {
        lock.lock()
        defer { lock.unlock() }
        return body(&value)
    }
}

extension PDFDocument {
    func find(_ query: String) -> [PDFSelection] {
        query.isBlank ? [] : findString(query, withOptions: [.caseInsensitive])
    }
}

extension PDFPage {
    func find(_ query: String) -> [PDFSelection] {
        query.isBlank ? [] : ((string ?? "") as NSString).ranges(of: query, options: [.caseInsensitive]).compactMap(selection(for:))
    }
}

private extension String {
    var isBlank: Bool {
        trimmingCharacters(in: .whitespaces).isEmpty
    }
}

extension NSString {
    func ranges(of term: String, options: NSString.CompareOptions = [.caseInsensitive, .diacriticInsensitive]) -> [NSRange] {
        var out: [NSRange] = []
        var from = 0
        while from < length {
            let found = range(of: term, options: options, range: NSRange(from ..< length))
            guard found.location != NSNotFound else { break }
            out.append(found)
            from = max(NSMaxRange(found), found.location + 1)
        }
        return out
    }

    func snippet(_ found: NSRange, context: Int = 40) -> AttributedString {
        let start = max(0, found.location - context)
        let end = min(length, NSMaxRange(found) + context)
        let piece = { (lower: Int, upper: Int) in
            self.substring(with: NSRange(lower ..< upper)).replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        }
        var match = AttributedString(piece(found.location, NSMaxRange(found)))
        match.inlinePresentationIntent = .stronglyEmphasized
        return AttributedString((start > 0 ? "…" : "") + piece(start, found.location)) + match
            + AttributedString(piece(NSMaxRange(found), end) + (end < length ? "…" : ""))
    }
}
