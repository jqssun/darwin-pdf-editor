import Foundation

@MainActor
enum AnnotationsMenu {
    static var nodes: [MenuNode] {
        AnnotationsGroup.allCases.enumerated().flatMap { index, group in
            (index > 0 ? [.divider] : []) + group.tools.map { tool in
                tool == .shapes
                    ? .submenu(tool.title, validate: #selector(ReaderController.shape(_:)), _shapes)
                    : .command(tool.title, #selector(ReaderController.annotationsTool(_:)), key: _key(tool.key), tag: tool.tag)
            }
        }
    }

    private static var _shapes: [MenuNode] {
        ShapeKind.plain.map(_shape) + [.section(ShapeKind.stampsTitle, ShapeKind.stamps.map(_shape))]
    }

    private static func _shape(_ kind: ShapeKind) -> MenuNode {
        .command(kind.title, #selector(ReaderController.shape(_:)), key: _key(kind.key), tag: kind.tag, symbol: kind.symbol)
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
    @objc func annotationsTool(_ sender: Any?) {
        if let editor = model.editor { Annotations.select(AnnotationsTool(tag: MenuSender.tag(of: sender)), editor: editor) }
    }

    @objc func shape(_ sender: Any?) {
        if let editor = model.editor { Annotations.select(ShapeKind(tag: MenuSender.tag(of: sender)), editor: editor) }
    }
}
