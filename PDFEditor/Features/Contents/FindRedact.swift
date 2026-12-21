import PDFKit
import SwiftUI

@MainActor
enum FindRedact {
    static var title: String {
        String(localized: "Find and Redact")
    }

    static func matches(_ query: String, in text: PDFDocument) -> [Int: [CGRect]] {
        var out: [Int: [CGRect]] = [:]
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return out }
        for selection in text.findString(query, withOptions: [.caseInsensitive]) {
            out.merge(selection.lineRects, uniquingKeysWith: +)
        }
        return out
    }
}

struct FindRedactControls: View {
    @ObservedObject var session: ContentsSession
    @State private var query = ""
    @State private var matches: [Int: [CGRect]]?
    @State private var working = false

    var body: some View {
        FormTextField("Find", text: $query)
            .onSubmit { matches = _find() }
            .onChange(of: query) { _ in matches = nil }
        if working {
            Text("Redacting…")
                .foregroundStyle(.secondary)
        } else if let matches {
            Text("\(matches.values.map(\.count).reduce(0, +)) matches")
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
            await session.redact(found, text: true)
            working = false
            matches = nil
        }
    }
}
