import Foundation

@MainActor
enum ContentsMenu {
    static var nodes: [MenuNode] {
        ContentsTool.allCases.flatMap { tool in
            [MenuNode.command(tool.title, #selector(ReaderController.contentsTool(_:)), tag: tool.tag)]
                + (tool == .redact ? [_findRedact, .command(applyTitle, #selector(ReaderController.applyRedactions(_:))), .divider] : [])
        }
    }

    static var applyTitle: String {
        String(localized: "Apply Redactions")
    }

    private static var _findRedact: MenuNode {
        .command(FindRedact.title, #selector(ReaderController.findRedact(_:)), key: MenuKey("f", [.command, .shift]))
    }
}

extension ReaderController {
    @objc func contentsTool(_ sender: Any?) {
        model.editor?.session(ContentsSession.self).select(ContentsTool(tag: MenuSender.tag(of: sender)))
    }

    @objc func findRedact(_ sender: Any?) {
        model.editor?.session(ContentsSession.self).select(.redact)
    }

    @objc func applyRedactions(_ sender: Any?) {
        guard let session = model.editor?.session(ContentsSession.self) else { return }
        Task { await session.applyMarks() }
    }
}
