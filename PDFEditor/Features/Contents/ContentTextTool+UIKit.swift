#if os(iOS)
import UIKit

extension ContentTextTool: UITextViewDelegate {
    func _attach(_ box: ContentTextBox) {
        box.view.delegate = self
        box.canvas.listen([.cancel]) { [weak self] _ in self?.commit() }
        box.canvas.onZoom = { [weak self, weak box] zoom in
            box?.rescale(to: zoom)
            self?._layout()
        }
    }

    func textViewDidChange(_ view: UITextView) {
        _typed()
    }

    func textViewDidChangeSelection(_ view: UITextView) {
        _sync()
    }

    func textView(_ view: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        if let font = _substitute(text, for: view.typingAttributes[.font]) { view.typingAttributes[.font] = font }
        return true
    }
}
#endif
