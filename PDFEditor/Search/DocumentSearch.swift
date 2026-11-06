import Foundation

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
final class DocumentSearch: ObservableObject {
    @Published private(set) var hits: [SearchHit] = []
    @Published private(set) var isSearching = false
    @Published var current: Int?

    weak var editor: DocumentEditor?
    private var terms: [String] = []
    private var marks: [Int: [CGRect]] = [:]
    private var task: Task<Void, Never>?
    private var texts: (revision: Int, pages: PageTexts)?

    func run(_ terms: [String]) {
        task?.cancel()
        hits = []
        marks = [:]
        current = nil
        self.terms = terms
        isSearching = editor != nil && !terms.isEmpty
        guard let editor, isSearching else { return }
        let revision = editor.store.revision
        let pages = texts.flatMap { $0.revision == revision ? $0.pages : nil } ?? PageTexts()
        texts = (revision, pages)
        let found = SearchEngine.hits(in: editor.store.data(), password: editor.doc.password, terms: terms, texts: pages)
        task = Task { [weak self] in
            for await batch in found where !Task.isCancelled {
                self?._add(batch)
            }
            if !Task.isCancelled { self?.isSearching = false }
        }
    }

    func refresh() {
        run(terms)
    }

    var hit: SearchHit? {
        hit(at: current)
    }

    func hit(at index: Int?) -> SearchHit? {
        index.flatMap { hits.indices.contains($0) ? hits[$0] : nil }
    }

    func step(_ delta: Int) {
        guard !hits.isEmpty else { return }
        current = current.map { ($0 + delta + hits.count) % hits.count } ?? (delta > 0 ? 0 : hits.count - 1)
    }

    func marks(on page: Int) -> [CGRect] {
        marks[page] ?? []
    }

    func focus(on page: Int) -> [CGRect] {
        hit.flatMap { $0.page == page ? $0.rects : nil } ?? []
    }

    private func _add(_ batch: [SearchHit]) {
        for hit in batch {
            marks[hit.page, default: []] += hit.rects
        }
        hits += batch
    }
}
