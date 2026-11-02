import AppKit
import SwiftUI

struct FormsMenu: View {
    @ObservedObject var editor: DocumentEditor

    var body: some View {
        ForEach(FormsTool.allCases) { tool in
            Button(tool.title) { editor.session(FormsSession.self).select(tool) }
        }
        Divider()
        Button("Clear Form") { _clear() }
            .disabled(FormField.widgets(in: editor.document).isEmpty)
    }

    private func _clear() {
        guard Confirm.ask(String(localized: "Do you really want to reset the form?"), action: String(localized: "Reset")) else { return }
        editor.formFiller.reset(editor: editor)
    }
}
