import PDFKit
import SwiftUI

@MainActor
enum FindRedact {
    static var title: String {
        String(localized: "Find and Redact…")
    }

    static func present(_ editor: DocumentEditor) {
        let name = editor.model?.fileName ?? ""
        Sheet.present(on: editor.presenter) { FindRedactView(editor: editor, name: name, close: $0) }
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

private struct FindRedactView: View {
    let editor: DocumentEditor
    let name: String
    let close: () -> Void
    @State private var query = ""
    @State private var matches: [Int: [CGRect]] = [:]
    @State private var working = false

    var body: some View {
        Dialog(
            String(localized: "Find and Redact in “\(name)”"),
            confirm: "Blackout All",
            busy: working,
            width: 380,
            onCancel: close,
            onConfirm: { _run(.blackout) }
        ) {
            TextField("Find", text: $query)
                .onSubmit { matches = FindRedact.matches(query, in: editor.text) }
                .onChange(of: query) { _ in matches = [:] }
            Text(working ? String(localized: "Redacting…") : String(localized: "\(matches.values.map(\.count).reduce(0, +)) matches"))
                .foregroundStyle(.secondary)
        } bar: { buttons in
            buttons.cancel
            Spacer()
            Button("Erase All") { _run(.erase) }
            buttons.confirm
        }
    }

    private func _run(_ style: RedactStyle) {
        if matches.isEmpty { matches = FindRedact.matches(query, in: editor.text) }
        guard !matches.isEmpty else { return Platform.beep() }
        working = true
        Task {
            await editor.session(ContentsSession.self).redact(matches, text: true, style: style)
            close()
        }
    }
}
