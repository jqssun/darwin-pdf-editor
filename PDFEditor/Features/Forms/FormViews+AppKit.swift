#if os(macOS)
import AppKit

final class FocusRing: NSView {
    var onCommand: ((KeyCommand) -> Bool)?

    override var acceptsFirstResponder: Bool {
        true
    }

    override var focusRingMaskBounds: NSRect {
        bounds
    }

    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds, xRadius: 2, yRadius: 2).fill()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func keyDown(with event: NSEvent) {
        guard let onCommand else { return super.keyDown(with: event) }
        if !KeyBindings.claim(event, command: onCommand, text: { $0 == " " && onCommand(.press) }) {
            super.keyDown(with: event)
        }
    }
}
#endif
