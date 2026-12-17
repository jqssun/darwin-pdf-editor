import Foundation

@MainActor
enum ContentsMenu {
    static var nodes: [MenuNode] {
        let tools = ContentsTool.allCases.flatMap { tool in
            [MenuNode.command(tool.title, #selector(ReaderController.contentsTool(_:)), tag: tool.tag)]
                + (tool == .redact ? [_findRedact, .divider] : [])
        }
        return tools + [.divider, HeaderFooterMenu.feed]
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
        if let editor = model.editor { FindRedact.present(editor) }
    }
}
