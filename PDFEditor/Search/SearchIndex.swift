import Foundation

struct SearchHit: Identifiable, Hashable {
    var page: Int
    var snippet: String

    var id: Int {
        page
    }
}

actor SearchIndex {
    private var pages: [String] = []
    private var documentGeneration = 0

    func prepare(forDocumentGeneration generation: Int) {
        guard generation > documentGeneration else { return }
        documentGeneration = generation
        pages = []
    }

    func replace(with pages: [String], documentGeneration: Int) -> Bool {
        guard documentGeneration >= self.documentGeneration else { return false }
        self.documentGeneration = documentGeneration
        self.pages = pages
        return true
    }

    func hits(matching query: String) -> [SearchHit] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return [] }
        var found: [SearchHit] = []
        for (index, text) in pages.enumerated() where text.localizedStandardContains(needle) {
            found.append(SearchHit(page: index, snippet: Self.snippet(in: text, around: needle)))
            if found.count == 200 { break }
        }
        return found
    }

    private static func snippet(in text: String, around needle: String) -> String {
        let collapsed = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        guard let range = collapsed.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) else {
            return String(collapsed.prefix(80))
        }
        let lower = collapsed.index(range.lowerBound, offsetBy: -40, limitedBy: collapsed.startIndex) ?? collapsed.startIndex
        let upper = collapsed.index(range.upperBound, offsetBy: 40, limitedBy: collapsed.endIndex) ?? collapsed.endIndex
        var excerpt = String(collapsed[lower ..< upper])
        if lower != collapsed.startIndex { excerpt = "…" + excerpt }
        if upper != collapsed.endIndex { excerpt += "…" }
        return excerpt
    }
}
