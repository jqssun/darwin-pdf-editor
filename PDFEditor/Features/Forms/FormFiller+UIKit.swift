#if os(iOS)
import SwiftUI

extension FormFiller {
    static func _comboFrame(_ widget: CGRect, font: UIFont) -> CGRect {
        widget
    }

    func _showCheck(_ lines: [String], from view: UIView, rect: CGRect) async {
        Popover.show(from: view, rect: rect) { _ in
            VStack(alignment: .leading, spacing: 4) {
                ForEach(lines, id: \.self) { Text($0) }
            }
            .padding()
        }
    }

    func _attach(_ inline: InlineEditor, editor: DocumentEditor) {
        inline.accessory = _bar(editor)
    }

    func _attach(_ view: KeyView, editor: DocumentEditor) {
        view.accessory = _bar(editor)
    }

    private func _bar(_ editor: DocumentEditor) -> UIView {
        if let bar { return bar }
        let made = UIToolbar.fields { [weak self, weak editor] delta in
            guard let self, let editor else { return }
            move(delta, from: focused, editor: editor)
        } done: { [weak self, weak editor] in
            guard let self, let editor else { return }
            end(editor: editor)
        }
        bar = made
        return made
    }
}
#endif
