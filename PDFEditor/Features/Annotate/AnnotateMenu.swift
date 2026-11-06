import Foundation

@MainActor
enum AnnotateMenu {
    static var nodes: [MenuNode] {
        AnnotateGroup.allCases.enumerated().flatMap { index, group in
            (index > 0 ? [.divider] : []) + group.tools.map { tool in
                tool == .shapes
                    ? .submenu(tool.title, validate: #selector(ReaderController.shape(_:)), _shapes)
                    : .command(tool.title, #selector(ReaderController.annotate(_:)), key: _key(tool.key), tag: tool.tag)
            }
        }
    }

    private static var _shapes: [MenuNode] {
        ShapeKind.allCases.map { .command(
            $0.title,
            #selector(ReaderController.shape(_:)),
            key: _key($0.key),
            tag: $0.tag,
            symbol: $0.symbol
        ) }
    }

    static var arrange: MenuNode {
        .feed(String(localized: "Arrange")) { owner in
            guard let editor = ReaderController.of(owner)?.model.editor else { return [] }
            return Arrange.items(for: editor.tool === editor.pointer ? editor.pointer.selection : [], editor: editor)
        }
    }

    private static func _key(_ key: String?) -> MenuKey? {
        key.map { MenuKey($0, [.control, .command]) }
    }
}

extension ReaderController {
    @objc func annotate(_ sender: Any?) {
        if let editor = model.editor { Annotate.select(AnnotateTool(tag: MenuSender.tag(of: sender)), editor: editor) }
    }

    @objc func shape(_ sender: Any?) {
        if let editor = model.editor { Annotate.select(ShapeKind(tag: MenuSender.tag(of: sender)), editor: editor) }
    }
}
