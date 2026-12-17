import Foundation

@MainActor
enum FormsMenu {
    static var nodes: [MenuNode] {
        let tools = FormsTool.allCases
        return tools.indices.flatMap { index in
            let tool = tools[index]
            let split = index > 0 && tools[index - 1].kind?.type != tool.kind?.type
            return (split ? [.divider] : [])
                + [MenuNode.command(tool.title, #selector(ReaderController.formsTool(_:)), tag: tool.tag)]
                + (tool == .fill ? [_clear] : [])
        }
    }

    private static var _clear: MenuNode {
        .command(FormsSession.clearTitle, #selector(ReaderController.clearForm(_:)))
    }
}

extension ReaderController {
    @objc func formsTool(_ sender: Any?) {
        model.editor?.session(FormsSession.self).select(FormsTool(tag: MenuSender.tag(of: sender)))
    }

    @objc func clearForm(_ sender: Any?) {
        model.editor?.session(FormsSession.self).clear()
    }
}
