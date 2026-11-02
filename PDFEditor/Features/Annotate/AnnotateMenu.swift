import SwiftUI

struct AnnotateMenu: View {
    @ObservedObject var editor: DocumentEditor

    var body: some View {
        ForEach(Array(AnnotateGroup.allCases.enumerated()), id: \.offset) { index, group in
            if index > 0 { Divider() }
            ForEach(group.tools, id: \.self) { tool in
                switch tool {
                case .shapes:
                    Menu(tool.title) {
                        ForEach(ShapeKind.allCases, id: \.self) { shape in
                            _item(shape.title, shape.key) { Annotate.select(shape, editor: editor) }
                        }
                    }
                default:
                    _item(tool.title, tool.key) { Annotate.select(tool, editor: editor) }
                }
            }
        }
    }

    private func _item(_ title: LocalizedStringKey, _ key: KeyEquivalent?, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .keyboardShortcut(key.map { KeyboardShortcut($0, modifiers: [.control, .command]) })
    }
}

struct ArrangeMenu: View {
    @ObservedObject var editor: DocumentEditor

    var body: some View {
        MenuNodes(nodes: Arrange.items(for: editor.tool === editor.pointer ? editor.pointer.selection : [], editor: editor))
    }
}
