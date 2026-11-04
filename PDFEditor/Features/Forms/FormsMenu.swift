import AppKit

@MainActor
enum FormsMenu {
    static var nodes: [MenuNode] {
        FormsTool.allCases.map { .command($0.title, #selector(ReaderWindowController.formsTool(_:)), tag: $0.tag) }
            + [.divider, .command(String(localized: "Clear Form"), #selector(ReaderWindowController.clearForm(_:)))]
    }
}

extension ReaderWindowController {
    @objc func formsTool(_ sender: NSMenuItem) {
        model.editor?.session(FormsSession.self).select(FormsTool(tag: sender.tag))
    }

    @objc func clearForm(_ sender: Any?) {
        guard let editor = model.editor,
              Confirm.ask(String(localized: "Do you really want to reset the form?"), action: String(localized: "Reset")) else { return }
        editor.formFiller.reset(editor: editor)
    }
}
