import AppKit
import SwiftUI

struct EditCommands: Commands {
    @FocusedObject private var editor: DocumentEditor?

    var body: some Commands {
        CommandGroup(after: .pasteboard) {
            Button("Paste and Match Style") { NSApp.sendAction(#selector(DocumentView.pasteAsPlainText(_:)), to: nil, from: nil) }
                .keyboardShortcut("v", modifiers: [.command, .option, .shift])
                .disabled(editor?.mode != .edit)
            Button("Duplicate") { NSApp.sendAction(#selector(DocumentView.duplicate(_:)), to: nil, from: nil) }
                .keyboardShortcut("d")
                .disabled(editor?.mode != .edit)
        }
    }
}

struct EditMenu: View {
    let editor: DocumentEditor

    var body: some View {
        ForEach(EditTool.allCases) { tool in
            Button(tool.title) { editor.session(EditSession.self).select(tool) }
        }
        Divider()
        Button("Find and Redact…") { FindRedact.present(editor) }
            .keyboardShortcut("f", modifiers: [.command, .shift])
    }
}
