import AppKit

@MainActor
enum AnnotateMenu {
    static var nodes: [MenuNode] {
        AnnotateGroup.allCases.enumerated().flatMap { index, group in
            (index > 0 ? [.divider] : []) + group.tools.map { tool in
                tool == .shapes
                    ? .submenu(tool.title, validate: #selector(ReaderWindowController.shape(_:)), _shapes)
                    : .command(tool.title, #selector(ReaderWindowController.annotate(_:)), key: _key(tool.key), tag: tool.tag)
            }
        }
    }

    private static var _shapes: [MenuNode] {
        ShapeKind.allCases.map { .command(
            $0.title,
            #selector(ReaderWindowController.shape(_:)),
            key: _key($0.key),
            tag: $0.tag,
            symbol: $0.symbol
        ) }
    }

    static var arrange: MenuNode {
        .feed(String(localized: "Arrange")) {
            guard let editor = ReaderWindowController.main?.model.editor else { return [] }
            return Arrange.items(for: editor.tool === editor.pointer ? editor.pointer.selection : [], editor: editor)
        }
    }

    private static func _key(_ key: String?) -> MenuKey? {
        key.map { MenuKey($0, [.control, .command]) }
    }
}

extension ReaderWindowController {
    @objc func annotate(_ sender: NSMenuItem) {
        if let editor = model.editor { Annotate.select(AnnotateTool(tag: sender.tag), editor: editor) }
    }

    @objc func shape(_ sender: NSMenuItem) {
        if let editor = model.editor { Annotate.select(ShapeKind(tag: sender.tag), editor: editor) }
    }
}
