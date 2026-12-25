import PDFKit
import SwiftUI

@MainActor
enum FindRedact {
    static var title: String {
        String(localized: "Find and Redact")
    }

    static func matches(_ query: String, in text: PDFDocument) -> [Int: [CGRect]] {
        text.find(query).reduce(into: [:]) { $0.merge($1.lineRects, uniquingKeysWith: +) }
    }

    static func count(_ matches: [Int: [CGRect]]) -> Int {
        matches.values.map(\.count).reduce(0, +)
    }

    static func apply(_ query: String, found: [Int: [CGRect]], session: ContentsSession) async -> Int? {
        guard await session.redact(found, text: true) > 0 else { return nil }
        return count(matches(query, in: session.editor.text))
    }
}

struct FindRedactControls: View {
    @ObservedObject var session: ContentsSession
    @State private var query = ""
    @State private var matches: [Int: [CGRect]]?
    @State private var left = 0
    @State private var working = false

    var body: some View {
        FormTextField("Find", text: $query)
            .onSubmit { matches = _find() }
            .onChange(of: query) { _ in (matches, left) = (nil, 0) }
        if working {
            Text("Redacting…")
                .foregroundStyle(.secondary)
        } else if left > 0 {
            Text("\(left) matches remain")
                .foregroundStyle(.red)
        } else if let matches {
            Text("\(FindRedact.count(matches)) matches")
                .foregroundStyle(.secondary)
        }
        Button("Apply", action: _run)
            .disabled(working || query.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    private func _find() -> [Int: [CGRect]] {
        FindRedact.matches(query, in: session.editor.text)
    }

    private func _run() {
        let found = matches ?? _find()
        matches = found
        guard !found.isEmpty else { return Platform.beep() }
        working = true
        Task {
            left = await FindRedact.apply(query, found: found, session: session) ?? 0
            working = false
            matches = nil
        }
    }
}
