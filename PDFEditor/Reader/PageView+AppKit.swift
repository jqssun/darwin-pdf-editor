#if os(macOS)
import AppKit

extension PageTile {
    override var isFlipped: Bool {
        true
    }

    override var isOpaque: Bool {
        true
    }

    override var wantsUpdateLayer: Bool {
        true
    }

    override func updateLayer() {
        layer.map(_style)
    }

    func _setUp() {
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    @objc func _themed() {
        sheet.contentFilters = theme.filters
        needsDisplay = true
    }
}

extension PageView {
    override func _themed() {
        super._themed()
        overlay.contentFilters = theme.filters
    }

    func _setUpLayers() {
        for view: NSView in [overlay.blend, overlay.marks] {
            view.compositingFilter = CIFilter(name: "CIMultiplyBlendMode")
        }
        for view: NSView in [overlay.under, overlay.marks, overlay.decor] {
            view.frame = bounds
            view.autoresizingMask = [.width, .height]
        }
    }

    func _align(_ rect: CGRect) -> CGRect {
        backingAlignedRect(rect, options: .alignAllEdgesOutward)
    }

    func _showDetail() {
        detail.image = detailImage
    }

    func _rescaled(by ratio: CGFloat) {}

    func _backdropChanged() {}

    func _cleared() {}
}

extension BitmapView {
    override var wantsUpdateLayer: Bool {
        true
    }

    override func updateLayer() {
        layer?.contents = image
        layer?.contentsGravity = gravity
    }

    func _refresh() {
        needsDisplay = true
    }
}
#endif
