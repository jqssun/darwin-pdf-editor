import AppKit

/// system focus ring over non text widget
final class FocusRing: NSView {
    var onCommand: ((Selector) -> Bool)?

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
        // space has no binding so it comes as typed text and presses widget
        let press = #selector(NSControl.performClick(_:))
        if !KeyBindings.claim(event, command: onCommand, text: { $0 == " " && onCommand(press) }) {
            super.keyDown(with: event)
        }
    }
}
