#if os(iOS)
import UIKit

extension UIView {
    var renderSpace: CGColorSpace {
        let name = traitCollection.displayGamut == .P3 ? CGColorSpace.displayP3 : CGColorSpace.sRGB
        return CGColorSpace(name: name) ?? CGColorSpaceCreateDeviceRGB()
    }
}

struct Raster: @unchecked Sendable {
    let backing: Backing
    let sketch: Sketch
    let theme: Theme

    func image() -> CGImage? {
        guard let context = backing.context() else { return nil }
        sketch.draw(in: context)
        return context.finished(theme)
    }
}

extension PageCanvas {
    override func setNeedsDisplay() {
        layer.setNeedsDisplay()
    }

    func _image(painting paint: (CGContext) -> Void, in context: CGContext) -> CGImage? {
        traitCollection.performAsCurrent { paint(context) }
        return context.finished(theme)
    }

    func _draw(_ raster: Raster) -> CGImage? {
        var image: CGImage?
        traitCollection.performAsCurrent { image = raster.image() }
        return image
    }
}

extension BlendOverlay {
    override func setNeedsDisplay() {
        changed?()
    }

    override func display(_ layer: CALayer) {}

    var raster: Raster? {
        guard let source, let page = source.page, let backing else { return nil }
        return source._raster(page, multiplied: true, backing: backing, theme: theme)
    }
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

    var _shows: Bool {
        shown.layer.contents != nil
    }

    var holds: Bool {
        held == frame
    }

    func _hold() {
        held = frame
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        _moved()
    }

    override func display(_ layer: CALayer) {
        guard !isPending else { return }
        let region = frame
        guard let page, let backing, let raster = _raster(page, multiplied: false, backing: backing, theme: theme) else {
            return _show(nil, in: region)
        }
        guard raster.sketch.isPortable else { return _show(_draw(raster), in: region) }
        painting.run({ raster.image()?.prepared() }) { [weak self] in self?._land($0, in: region) }
    }

    func _raster(_ page: Page, multiplied: Bool, backing: Backing, theme: Theme) -> Raster? {
        let found = art(page, multiplied: multiplied)
        guard !found.annots.isEmpty, let sketch = sketch(page, art: found) else { return nil }
        return Raster(backing: backing, sketch: sketch, theme: theme)
    }

    func clear() {
        painting.cancel()
        held = nil
        shown.layer.contents = nil
    }

    private func _show(_ image: CGImage?, in region: CGRect) {
        painting.cancel()
        _present(image, in: region)
        _release()
    }

    private func _land(_ image: CGImage?, in region: CGRect) {
        _present(image, in: region)
        if !painting.isBusy { _release() }
    }

    private func _present(_ image: CGImage?, in region: CGRect) {
        shown.frame = region
        shown.layer.contents = image
    }

    private func _release() {
        guard held != nil else { return }
        held = nil
        decor.needsDisplay = true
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
        let (blank, pending, held) = MainActor.assumeIsolated {
            (owner as? DecorOverlay).map { ($0.isBlank, $0.isPending, $0.source?.holds == true) } ?? (false, false, false)
        }
        guard !held else { return }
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

    func finished(_ theme: Theme) -> CGImage? {
        guard !isClear else { return nil }
        theme.apply(to: self)
        return makeImage()
    }
}
#endif
