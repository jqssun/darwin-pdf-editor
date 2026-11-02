import PDFKit
import SwiftUI

struct AnnotateMenu: View {
    @ObservedObject var editor: DocumentEditor

    var body: some View {
        ForEach(Array(AnnotateGroup.allCases.enumerated()), id: \.offset) { index, group in
            if index > 0 { Divider() }
            ForEach(group.tools, id: \.self) { tool in
                switch tool {
                case .underline:
                    Menu(tool.title) {
                        ForEach(UnderlineStyle.allCases, id: \.self) { style in
                            _item(style.title, style.key) { Annotate.select(style, editor: editor) }
                        }
                    }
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
        Divider()
        Menu("Color") {
            ForEach(0 ..< 4, id: \.self) { slot in
                Button("Color \(slot + 1)") { Annotate.color(slot, editor: editor) }
                    .keyboardShortcut(KeyEquivalent(Character(String(slot + 1))), modifiers: [.shift, .option, .command])
            }
            Button("Custom") { Annotate.color(nil, editor: editor) }
                .keyboardShortcut("5", modifiers: [.shift, .option, .command])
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
