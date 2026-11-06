import Foundation

@MainActor
enum FormsMenu {
    static var nodes: [MenuNode] {
        FormsTool.allCases.map { .command($0.title, #selector(ReaderController.formsTool(_:)), tag: $0.tag) }
            + [.divider, .command(String(localized: "Clear Form"), #selector(ReaderController.clearForm(_:)))]
    }
}

extension ReaderController {
    @objc func formsTool(_ sender: Any?) {
        model.editor?.session(FormsSession.self).select(FormsTool(tag: MenuSender.tag(of: sender)))
    }

    @objc func clearForm(_ sender: Any?) {
        guard let editor = model.editor else { return }
        Task {
            guard await Confirm.ask(
                String(localized: "Do you really want to reset the form?"),
                action: String(localized: "Reset"),
                on: editor.presenter
            ) else { return }
            editor.formFiller.reset(editor: editor)
        }
    }
}
