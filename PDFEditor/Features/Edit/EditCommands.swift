import AppKit
import SwiftUI

struct EditCommands: Commands {
    @FocusedObject private var model: ReaderModel?

    var body: some Commands {
        CommandGroup(after: .pasteboard) {
            Button("Paste and Match Style") { NSApp.sendAction(#selector(DocumentView.pasteAsPlainText(_:)), to: nil, from: nil) }
                .keyboardShortcut("v", modifiers: [.command, .option, .shift])
                .disabled(model?.editor?.mode != .edit)
            Button("Duplicate") { NSApp.sendAction(#selector(DocumentView.duplicate(_:)), to: nil, from: nil) }
                .keyboardShortcut("d")
                .disabled(model?.editor?.mode != .edit)
        }
        CommandGroup(after: .textEditing) {
            Button("Find and Redact…") {
                if let editor = model?.editor { FindRedact.present(editor) }
            }
            .keyboardShortcut("f", modifiers: [.command, .shift])
            .disabled(model?.editor == nil)
        }
        CommandMenu("Edit PDF") {
            ForEach(EditTool.allCases) { tool in
                Button(tool.title) {
                    UserDefaults.standard.set(tool.rawValue, forKey: EditSettings.tool)
                    if model?.editor?.mode != .edit { model?.editor?.choose(.edit) }
                }
                .disabled(model?.editor == nil)
            }
        }
    }
}
