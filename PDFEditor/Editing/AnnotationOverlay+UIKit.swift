#if os(iOS)
import UIKit

extension UIView {
    var renderSpace: CGColorSpace {
        let name = traitCollection.displayGamut == .P3 ? CGColorSpace.displayP3 : CGColorSpace.sRGB
        return CGColorSpace(name: name) ?? CGColorSpaceCreateDeviceRGB()
    }
}

extension PageCanvas {
    override func setNeedsDisplay() {
        layer.setNeedsDisplay()
    }

    override func display(_ layer: CALayer) {
        guard !isPending else { return }
        layer.contents = render()
    }

    func _image(painting paint: (CGContext) -> Void, in context: CGContext) -> CGImage? {
        traitCollection.performAsCurrent { paint(context) }
        guard !context.isClear else { return nil }
        theme.apply(to: context)
        return context.makeImage()
    }
}

extension BlendOverlay {
    override func setNeedsDisplay() {
        changed?()
    }

    override func display(_ layer: CALayer) {}
}

extension MarkOverlay {
    override func setNeedsDisplay() {
        painted = false
        changed?()
    }

    override func display(_ layer: CALayer) {}

    var output: CGImage? {
        if !painted {
            image = render()
            painted = true
        }
        return image
    }
}

extension AnnotationOverlay {
    var followers: [UIView] {
        [blend, under, marks, decor]
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        _moved()
    }
}

extension DecorOverlay {
    override class var layerClass: AnyClass {
        _DecorLayer.self
    }
}

private final class _DecorLayer: CALayer {
    override func display() {
        nonisolated(unsafe) let owner = delegate
        let (blank, pending) = MainActor.assumeIsolated {
            (owner as? DecorOverlay).map { ($0.isBlank, $0.isPending) } ?? (false, false)
        }
        if blank {
            contents = nil
        } else if !pending {
            super.display()
        }
    }
}

private extension CGContext {
    var isClear: Bool {
        guard let data else { return false }
        let count = bytesPerRow * height
        return data.load(as: UInt8.self) == 0 && memcmp(data, data + 1, count - 1) == 0
    }
}
#endif
