#if os(macOS)
import AppKit

extension ContentTextTool: NSTextViewDelegate {
    func _attach(_ box: ContentTextBox) {
        box.view.delegate = self
    }

    func textDidChange(_ notification: Notification) {
        _typed()
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        _sync()
    }

    func textView(_ view: NSTextView, shouldChangeTextIn range: NSRange, replacementString text: String?) -> Bool {
        if let font = _substitute(text, for: view.typingAttributes[.font]) { view.typingAttributes[.font] = font }
        return true
    }

    func textView(_ view: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard KeyCommand(selector) == .cancel else { return false }
        commit()
        return true
    }

    func undoManager(for view: NSTextView) -> UndoManager? {
        undo
    }
}
#endif
