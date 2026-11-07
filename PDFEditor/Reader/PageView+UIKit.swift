#if os(iOS)
import UIKit

extension PageTile {
    func _setUp() {
        _style(layer)
    }

    @objc func _themed() {
        _style(layer)
        _showThumbnail()
    }
}

extension PageView {
    func _setUpLayers() {
        insertSubview(backdrop, aboveSubview: sheet)
        insertSubview(overlay.shown, belowSubview: overlay)
        backdrop.compose = { [unowned self] in _compose() }
        for canvas in [overlay.blend, overlay.under, overlay.marks] as [PageCanvas] {
            canvas.changed = { [unowned self] in backdrop.setNeedsDisplay() }
        }
    }

    override func _themed() {
        super._themed()
        overlay.theme = theme
        _showDetail()
        backdrop.setNeedsDisplay()
    }

    override func _showThumbnail() {
        backdrop.theming.cancel()
        guard theme != .day, let image = thumbnail else { return base.image = thumbnail }
        let theme = theme
        backdrop.theming.run({ theme.apply(image)?.prepared() }) { [weak self] in self?.base.image = $0 }
    }

    func _showDetail() {
        detail.image = theme == .day ? detailImage : nil
    }

    func _align(_ rect: CGRect) -> CGRect {
        let scale = backingScale
        let device = convert(rect, to: nil)
        let minX = (device.minX * scale).rounded(.down) / scale
        let minY = (device.minY * scale).rounded(.down) / scale
        let maxX = (device.maxX * scale).rounded(.up) / scale
        let maxY = (device.maxY * scale).rounded(.up) / scale
        return convert(CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY), from: nil)
    }

    func _rescaled(by ratio: CGFloat) {
        backdrop.composing.cancel()
        overlay.painting.cancel()
        let scale = CGAffineTransform(scaleX: ratio, y: ratio)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backdrop.frame = backdrop.frame.applying(scale)
        overlay.shown.frame = overlay.shown.frame.applying(scale)
        backdrop.cut.setAffineTransform(backdrop.cut.affineTransform().scaledBy(x: ratio, y: ratio))
        CATransaction.commit()
    }

    func _backdropChanged() {
        backdrop.setNeedsDisplay()
    }

    func _cleared() {
        selection = []
        overlay.clear()
        _clearBackdrop()
    }

    func _select(fresh: Bool) {
        if selection.isEmpty { backdrop.tint.layer.contents = nil }
        if fresh || backdrop.tint.layer.contents == nil { backdrop.setNeedsDisplay() }
        _cut()
    }

    private func _cut() {
        guard let page = overlay.page else { return }
        let origin = backdrop.frame.origin
        let map = PageGeometry(page: page, zoom: zoom).toView.concatenating(CGAffineTransform(translationX: -origin.x, y: -origin.y))
        let path = CGMutablePath()
        path.addRects(selection.map { $0.applying(map) })
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backdrop.cut.setAffineTransform(.identity)
        backdrop.cut.path = path
        CATransaction.commit()
    }

    private func _compose() {
        let region = overlay.frame
        guard !overlay.isPending else { return }
        let (blend, under, marks) = (overlay.blend.raster, overlay.under.output, overlay.marks.output)
        let shows = theme != .day || under != nil || marks != nil
        guard shows || blend != nil || !selection.isEmpty, !region.isEmpty, window != nil else { return _clearBackdrop() }
        let job = _Composite(
            region: region,
            bounds: bounds,
            scale: backingScale,
            space: renderSpace,
            thumbnail: thumbnail,
            detail: detailImage,
            detailFrame: detailFrame,
            under: under,
            blend: blend.flatMap { $0.sketch.isPortable ? nil : overlay.blend._draw($0) },
            raster: blend.flatMap { $0.sketch.isPortable ? $0 : nil },
            marks: marks,
            theme: theme,
            paper: theme.paper.cgColor,
            tint: selection.isEmpty ? nil : PlatformColor.selectedTextBackground.light,
            shows: shows
        )
        backdrop.composing.run(job.render) { [weak self] result in
            guard let self else { return }
            backdrop.frame = region
            backdrop.layer.contents = result.backdrop
            backdrop.tint.layer.contents = selection.isEmpty ? nil : result.tint
            _cut()
        }
    }

    private func _clearBackdrop() {
        backdrop.composing.cancel()
        backdrop.layer.contents = nil
        backdrop.tint.layer.contents = nil
    }
}

final class PageBackdrop: LayerView {
    let tint = UIView()
    let cut = CAShapeLayer()
    let composing = Offload()
    let theming = Offload()
    var compose: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        tint.isUserInteractionEnabled = false
        tint.layer.mask = cut
        fill(tint)
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func setNeedsDisplay() {
        layer.setNeedsDisplay()
    }

    override func display(_ layer: CALayer) {
        compose?()
    }
}

private struct _Composite {
    let region: CGRect
    let bounds: CGRect
    let scale: CGFloat
    let space: CGColorSpace
    let thumbnail: CGImage?
    let detail: CGImage?
    let detailFrame: CGRect
    let under: CGImage?
    let blend: CGImage?
    let raster: Raster?
    let marks: CGImage?
    let theme: Theme
    let paper: CGColor
    let tint: CGColor?
    let shows: Bool

    func render() -> (backdrop: CGImage?, tint: CGImage?) {
        let width = Int((region.width * scale).rounded()), height = Int((region.height * scale).rounded())
        let all = CGRect(x: 0, y: 0, width: width, height: height)
        guard let context = CGContext.render(width: width, height: height, space: space, alpha: true) else { return (nil, nil) }
        for (image, rect) in [(thumbnail, bounds), (detail, detailFrame)] {
            guard let image, rect.width > 0, rect.height > 0 else { continue }
            context.draw(image, in: CGRect(
                x: (rect.minX - region.minX) * scale,
                y: (region.maxY - rect.maxY) * scale,
                width: rect.width * scale,
                height: rect.height * scale
            ))
        }
        if let under { context.draw(under, in: all) }
        let blend = blend ?? raster?.image()
        if let blend {
            context.setBlendMode(.multiply)
            context.draw(blend, in: all)
        }
        theme.apply(to: context)
        context.setBlendMode(.destinationOver)
        context.setFillColor(paper)
        context.fill(all)
        if let marks {
            context.setBlendMode(.multiply)
            context.draw(marks, in: all)
        }
        guard let backdrop = context.makeImage() else { return (nil, nil) }
        let shown = shows || blend != nil
        return (shown ? backdrop.prepared() : nil, tint.flatMap { _tint(backdrop, color: $0, in: all)?.prepared() })
    }

    private func _tint(_ backdrop: CGImage, color: CGColor, in rect: CGRect) -> CGImage? {
        guard let context = CGContext.render(width: Int(rect.width), height: Int(rect.height), space: space) else { return nil }
        context.setFillColor(color)
        context.fill(rect)
        context.setBlendMode(.multiply)
        context.draw(backdrop, in: rect)
        return context.makeImage()
    }
}

extension BitmapView {
    func _refresh() {
        layer.contents = image
        layer.contentsGravity = gravity
        if window != nil { layer.contentsScale = backingScale }
    }
}
#endif
