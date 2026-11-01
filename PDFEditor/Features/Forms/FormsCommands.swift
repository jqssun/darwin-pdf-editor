import AppKit
import SwiftUI

struct FormsCommands: Commands {
    @FocusedObject private var model: ReaderModel?

    var body: some Commands {
        CommandGroup(after: .pasteboard) {
            Divider()
            Button("Clear Form") { _clear() }
                .disabled(model?.editor.map { FormField.widgets(in: $0.document).isEmpty } ?? true)
        }
    }

    @MainActor
    private func _clear() {
        guard let editor = model?.editor, let filler = editor.formFiller as? FormFiller else { return }
        let alert = NSAlert()
        alert.messageText = String(localized: "Do you really want to reset the form?")
        alert.addButton(withTitle: String(localized: "Reset"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        filler.reset(editor: editor)
    }
}
