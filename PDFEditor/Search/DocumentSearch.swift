import AppKit
import PDFKit

enum SearchMode: String, CaseIterable {
    case any
    case phrase

    static let key = "PDFEditor.search.mode"

    var title: String {
        switch self {
        case .any: String(localized: "Any Match")
        case .phrase: String(localized: "Exact Phrase")
        }
    }

    func terms(_ query: String) -> [String] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        guard self == .any else { return [trimmed] }
        return trimmed.split(whereSeparator: \.isWhitespace).map(String.init).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }
}

@MainActor
final class DocumentSearch: NSObject, ObservableObject {
    @Published private(set) var hits: [PDFSelection] = []
    @Published private(set) var isSearching = false
    @Published var current: Int? {
        didSet { [oldValue, current].compactMap(_hit).flatMap(\.indices).forEach { editor?.redraw(page: $0) } }
    }

    weak var editor: DocumentEditor?
    private var terms: [String] = []
    private var pending: [PDFSelection] = []
    private var marks: [Int: [CGRect]] = [:]
    private weak var document: PDFDocument?

    func run(_ terms: [String]) {
        _stop()
        let touched = marks.keys
        hits = []
        marks = [:]
        current = nil
        self.terms = terms
        touched.forEach { editor?.redraw(page: $0) }
        guard let text = editor?.text, !terms.isEmpty else { return }
        document = text
        text.delegate = self
        isSearching = true
        text.beginFindStrings(terms, withOptions: [.caseInsensitive, .diacriticInsensitive])
    }

    func refresh() {
        run(terms)
    }

    func marks(on page: Int) -> [CGRect] {
        marks[page] ?? []
    }

    func focus(on page: Int) -> [CGRect] {
        _hit(current)?.lineRects(at: page) ?? []
    }

    private func _hit(_ index: Int?) -> PDFSelection? {
        index.flatMap { hits.indices.contains($0) ? hits[$0] : nil }
    }

    /// delegate off first since cancel reports end synchronously
    private func _stop() {
        document?.delegate = nil
        document?.cancelFindString()
        document = nil
        pending = []
        isSearching = false
    }

    /// multi term finds group by term within page
    private func _flush() {
        guard !pending.isEmpty else { return }
        let batch = pending.sorted { $0.location < $1.location }
        pending = []
        for hit in batch {
            for (page, rects) in hit.lineRects {
                marks[page, default: []] += rects
            }
        }
        hits += batch
        Set(batch.flatMap(\.indices)).forEach { editor?.redraw(page: $0) }
    }
}

extension DocumentSearch: @preconcurrency PDFDocumentDelegate {
    func didMatchString(_ instance: PDFSelection) {
        pending.append(instance)
    }

    func documentDidEndPageFind(_ notification: Notification) {
        _flush()
    }

    func documentDidEndDocumentFind(_ notification: Notification) {
        _flush()
        document?.delegate = nil
        document = nil
        isSearching = false
    }
}

extension PDFSelection {
    var location: (page: Int, offset: Int) {
        guard let page = pages.first else { return (0, 0) }
        return (page.document?.index(for: page) ?? 0, range(at: 0, on: page).location)
    }

    func snippet(context: Int = 40) -> AttributedString {
        guard let page = pages.first, let text = page.string.map(NSString.init(string:)) else { return AttributedString(string ?? "") }
        let found = range(at: 0, on: page)
        guard found.location != NSNotFound, NSMaxRange(found) <= text.length else { return AttributedString(string ?? "") }
        let start = max(0, found.location - context)
        let end = min(text.length, NSMaxRange(found) + context)
        let piece = { (lower: Int, upper: Int) in
            text.substring(with: NSRange(lower ..< upper)).replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        }
        var match = AttributedString(piece(found.location, NSMaxRange(found)))
        match.inlinePresentationIntent = .stronglyEmphasized
        return AttributedString((start > 0 ? "…" : "") + piece(start, found.location)) + match
            + AttributedString(piece(NSMaxRange(found), end) + (end < text.length ? "…" : ""))
    }
}
