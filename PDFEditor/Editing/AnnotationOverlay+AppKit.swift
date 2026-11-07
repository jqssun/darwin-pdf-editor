#if os(macOS)
import AppKit
import CoreImage

extension NSView {
    var renderSpace: CGColorSpace {
        window?.colorSpace?.cgColorSpace ?? CGDisplayCopyColorSpace(CGMainDisplayID())
    }
}

extension PageCanvas {
    override var wantsUpdateLayer: Bool {
        true
    }

    override func updateLayer() {
        guard !isPending else { return }
        layer?.contents = render()
    }

    func _image(painting paint: (CGContext) -> Void, in context: CGContext) -> CGImage? {
        effectiveAppearance.performAsCurrentDrawingAppearance { paint(context) }
        return context.makeImage()
    }
}

extension AnnotationOverlay {
    var followers: [NSView] {
        [blend]
    }

    var _shows: Bool {
        layer?.contents != nil
    }

    func _hold() {}

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        _moved()
    }
}

extension BlendOverlay {
    override func makeBackingLayer() -> CALayer {
        let layer = super.makeBackingLayer()
        layer.compositingFilter = CIFilter(name: "CIMultiplyBlendMode")
        return layer
    }
}

extension MarkOverlay {
    override var wantsUpdateLayer: Bool {
        false
    }

    override func makeBackingLayer() -> CALayer {
        let layer = super.makeBackingLayer()
        if kind == .marks { layer.compositingFilter = CIFilter(name: "CIMultiplyBlendMode") }
        return layer
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = CGContext.current else { return }
        painter()?(context)
    }
}
#endif
