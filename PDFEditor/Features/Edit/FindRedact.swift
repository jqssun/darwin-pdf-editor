import AppKit
import PDFKit
import SwiftUI

@MainActor
enum FindRedact {
    static func present(_ editor: DocumentEditor) {
        let window = NSApp.keyWindow ?? NSApp.mainWindow
        var sheet: NSWindow?
        sheet = Sheet.show(FindRedactView(editor: editor, name: window?.title ?? "") { sheet.map(Sheet.close) }, on: window)
    }

    static func matches(_ query: String, in document: PDFDocument) -> [Int: [CGRect]] {
        var out: [Int: [CGRect]] = [:]
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return out }
        for selection in document.findString(query, withOptions: [.caseInsensitive]) {
            for page in selection.pages {
                let rects = selection.selectionsByLine().filter { $0.pages.contains(page) }.map { $0.bounds(for: page) }
                out[document.index(for: page), default: []] += rects
            }
        }
        return out
    }

    @discardableResult
    static func redact(_ matches: [Int: [CGRect]], style: RedactStyle, editor: DocumentEditor) -> Int {
        let session = EditSession(editor: editor)
        let edits = matches.keys.sorted().compactMap { session.redaction(matches[$0] ?? [], on: $0, text: true, style: style) }
        return session.commit(edits, name: String(localized: "Redact"))?.count ?? 0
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
        VStack(alignment: .leading, spacing: 12) {
            Text("Find and Redact in “\(name)”")
                .font(.headline)
            TextField("Find", text: $query)
                .onSubmit { matches = FindRedact.matches(query, in: editor.document) }
                .onChange(of: query) { _, _ in matches = [:] }
            Text(working ? String(localized: "Redacting...") : String(localized: "\(matches.values.map(\.count).reduce(0, +)) matches"))
                .foregroundStyle(.secondary)
            HStack {
                Button("Cancel", action: close)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Erase All") { _run(.erase) }
                Button("Blackout All") { _run(.blackout) }
                    .keyboardShortcut(.defaultAction)
            }
            .disabled(working)
        }
        .padding(20)
        .frame(width: 420)
    }

    private func _run(_ style: RedactStyle) {
        if matches.isEmpty { matches = FindRedact.matches(query, in: editor.document) }
        guard !matches.isEmpty else { return NSSound.beep() }
        working = true
        FindRedact.redact(matches, style: style, editor: editor)
        close()
    }
}
