import AppKit

@MainActor
enum EditCommands {
    static var nodes: [MenuNode] {
        [
            .command(
                String(localized: "Paste and Match Style"),
                #selector(DocumentView.pasteAsPlainText(_:)),
                key: MenuKey("v", [.command, .option, .shift])
            ),
            .command(String(localized: "Duplicate"), #selector(DocumentView.duplicate(_:)), key: "d")
        ]
    }
}

@MainActor
enum EditMenu {
    static var nodes: [MenuNode] {
        EditTool.allCases.map { .command($0.title, #selector(ReaderWindowController.editTool(_:)), tag: $0.tag) }
            + [
                .divider,
                .command(
                    String(localized: "Find and Redact…"),
                    #selector(ReaderWindowController.findRedact(_:)),
                    key: MenuKey("f", [.command, .shift])
                )
            ]
    }
}

extension ReaderWindowController {
    @objc func editTool(_ sender: NSMenuItem) {
        model.editor?.session(EditSession.self).select(EditTool(tag: sender.tag))
    }

    @objc func findRedact(_ sender: Any?) {
        if let editor = model.editor { FindRedact.present(editor) }
    }
}
