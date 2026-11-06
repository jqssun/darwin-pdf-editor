#if os(macOS)
import AppKit

extension FindBubble {
    override var wantsUpdateLayer: Bool {
        true
    }

    override func updateLayer() {
        layer?.contents = image
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    func _setUp() {
        wantsLayer = true
        let shadow = NSShadow()
        shadow.shadowColor = .black.withAlphaComponent(0.35)
        shadow.shadowBlurRadius = 3
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        self.shadow = shadow
    }

    func _fade() async {
        await NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.3
            animator().alphaValue = 0
        }
        removeFromSuperview()
    }
}
#endif
