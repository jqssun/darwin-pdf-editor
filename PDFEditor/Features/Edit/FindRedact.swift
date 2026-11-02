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
        VStack(alignment: .leading, spacing: 12) {
            Text("Find and Redact in “\(name)”")
                .font(.headline)
            TextField("Find", text: $query)
                .onSubmit { matches = FindRedact.matches(query, in: editor.text) }
                .onChange(of: query) { _, _ in matches = [:] }
            Text(working ? String(localized: "Redacting…") : String(localized: "\(matches.values.map(\.count).reduce(0, +)) matches"))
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
        if matches.isEmpty { matches = FindRedact.matches(query, in: editor.text) }
        guard !matches.isEmpty else { return NSSound.beep() }
        working = true
        editor.session(EditSession.self).redact(matches, text: true, style: style)
        close()
    }
}
