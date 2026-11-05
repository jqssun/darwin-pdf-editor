import PDFKit
import SwiftUI
#if os(macOS)
import AppKit
#endif

@MainActor
enum FindRedact {
    static func present(_ editor: DocumentEditor) {
        #if os(macOS)
        let name = (NSApp.keyWindow ?? NSApp.mainWindow)?.title ?? ""
        #else
        let name = ReaderController.main?.model.fileName ?? ""
        #endif
        Sheet.present { FindRedactView(editor: editor, name: name, close: $0) }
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
                .onChange(of: query) { _ in matches = [:] }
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
        .sheetWidth(420)
        #if os(iOS)
        .textFieldStyle(.roundedBorder)
        #endif
    }

    private func _run(_ style: RedactStyle) {
        if matches.isEmpty { matches = FindRedact.matches(query, in: editor.text) }
        guard !matches.isEmpty else { return Platform.beep() }
        working = true
        Task {
            await editor.session(EditSession.self).redact(matches, text: true, style: style)
            close()
        }
    }
}
