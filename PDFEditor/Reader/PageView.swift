import QuartzCore
#if os(macOS)
import AppKit
#else
import CoreImage
import UIKit
#endif

class PageTile: LayerView {
    var thumbnail: CGImage? {
        get { base.image }
        set {
            guard newValue !== base.image else { return }
            base.image = newValue
            backdropChanged()
        }
    }

    var theme = Theme.day {
        didSet {
            guard theme != oldValue else { return }
            #if os(macOS)
            sheet.contentFilters = theme.filters
            #else
            base.theme = theme
            #endif
            needsDisplay = true
        }
    }

    let sheet = PlatformView()
    private let base = BitmapView()

    override init(frame frameRect: CGRect) {
        super.init(frame: frameRect)
        #if os(macOS)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        sheet.wantsLayer = true
        #else
        sheet.isUserInteractionEnabled = false
        #endif
        for view in [sheet, base] {
            view.frame = bounds
            view.autoresizingMask = [.width, .height]
        }
        addSubview(sheet)
        sheet.addSubview(base)
        #if os(iOS)
        setNeedsDisplay()
        #endif
    }

    required init?(coder: NSCoder) {
        nil
    }

    #if os(macOS)
    override var wantsUpdateLayer: Bool {
        true
    }

    override var isOpaque: Bool {
        true
    }

    override func updateLayer() {
        guard let layer else { return }
        _style(layer)
    }
    #else
    override func display(_ layer: CALayer) {
        _style(layer)
    }
    #endif

    func backdropChanged() {}

    private func _style(_ layer: CALayer) {
        layer.backgroundColor = theme.paper.cgColor
        layer.borderWidth = 1
        layer.borderColor = theme.edge.cgColor
    }
}

final class PageView: PageTile {
    var accessory: PlatformView? {
        didSet {
            guard accessory !== oldValue else { return }
            if let oldValue {
                let host = superview as? DocumentView
                let focused = host?.hasFocus(in: oldValue) == true
                oldValue.removeFromSuperview()
                if focused { host?.takeFocus() }
            }
            if let accessory {
                fill(accessory)
            }
        }
    }

    var marked = false {
        didSet { ribbon.isHidden = !marked }
    }

    private(set) var detailKey: RenderKey?
    let overlay = AnnotationOverlay()
    private let ribbon = Ribbon()
    private let detail = BitmapView()
    private var detailRect: CGRect = .zero
    private var exposed: CGRect = .zero
    private var zoom: CGFloat = 1
    #if os(iOS)
    var selection: [CGRect] = [] {
        didSet { if selection != oldValue { _select(fresh: oldValue.isEmpty) } }
    }

    private let tint = UIView()
    private let cut = CAShapeLayer()
    #endif

    override var theme: Theme {
        didSet {
            #if os(macOS)
            overlay.contentFilters = theme.filters
            #else
            detail.theme = theme
            overlay.theme = theme
            #endif
        }
    }

    override init(frame frameRect: CGRect) {
        super.init(frame: frameRect)
        sheet.addSubview(detail)
        sheet.addSubview(overlay.under)
        sheet.addSubview(overlay.blend)
        addSubview(overlay.marks)
        addSubview(overlay)
        addSubview(overlay.decor)
        ribbon.frame = _flip(CGRect(x: bounds.maxX - 10 - 14, y: 10, width: 14, height: 20))
        addSubview(ribbon)
        #if os(iOS)
        tint.isUserInteractionEnabled = false
        tint.layer.mask = cut
        insertSubview(tint, aboveSubview: overlay.marks)
        overlay.under.finish = { [unowned self] in self._under($0) }
        overlay.marks.finish = { [unowned self] in self._compose($0) }
        #endif
    }

    required init?(coder: NSCoder) {
        nil
    }

    func place(_ rect: CGRect, zoom: CGFloat) {
        frame = rect
        if zoom != self.zoom {
            overlay.rescale(by: zoom / self.zoom)
            #if os(iOS)
            _rescale(by: zoom / self.zoom)
            #endif
        }
        self.zoom = zoom
        for view in [overlay.under, overlay.marks, overlay.decor] {
            #if os(macOS)
            view.frame = bounds
            #endif
            view.zoom = zoom
        }
        expose(exposed)
        _layoutDetail()
    }

    func expose(_ rect: CGRect) {
        let shown = rect.intersection(bounds)
        let frame = shown.isNull ? .zero : _align(_flip(shown))
        exposed = shown.isNull ? .zero : _flip(frame)
        overlay.show(frame, origin: exposed.origin, zoom: zoom)
    }

    func exposes(_ rect: CGRect) -> Bool {
        exposed.insetBy(dx: -1, dy: -1).contains(rect.intersection(bounds))
    }

    func setDetail(_ image: CGImage, key: RenderKey, rect: CGRect) {
        detail.image = image
        detailKey = key
        detailRect = CGRect(x: rect.minX / zoom, y: rect.minY / zoom, width: rect.width / zoom, height: rect.height / zoom)
        _layoutDetail()
        backdropChanged()
    }

    func detailCovers(_ rect: CGRect, zoomMillis: Int, scaleTag: Int) -> Bool {
        guard case let .detail(_, keyZoom, keyScale, _) = detailKey, keyZoom == zoomMillis, keyScale == scaleTag else { return false }
        return _detailFrame.insetBy(dx: -1, dy: -1).contains(rect)
    }

    func reset() {
        thumbnail = nil
        detail.image = nil
        overlay.page = nil
        accessory = nil
        marked = false
        detailKey = nil
        detailRect = .zero
        #if os(iOS)
        selection = []
        #endif
        expose(.zero)
    }

    private var _detailFrame: CGRect {
        CGRect(x: detailRect.minX * zoom, y: detailRect.minY * zoom, width: detailRect.width * zoom, height: detailRect.height * zoom)
    }

    private func _layoutDetail() {
        detail.frame = _flip(_detailFrame)
    }

    private func _flip(_ rect: CGRect) -> CGRect {
        #if os(macOS)
        return CGRect(x: rect.minX, y: bounds.height - rect.maxY, width: rect.width, height: rect.height)
        #else
        return rect
        #endif
    }

    private func _align(_ rect: CGRect) -> CGRect {
        #if os(macOS)
        return backingAlignedRect(rect, options: .alignAllEdgesOutward)
        #else
        let scale = backingScale
        let device = convert(rect, to: nil)
        let minX = (device.minX * scale).rounded(.down) / scale
        let minY = (device.minY * scale).rounded(.down) / scale
        let maxX = (device.maxX * scale).rounded(.up) / scale
        let maxY = (device.maxY * scale).rounded(.up) / scale
        return convert(CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY), from: nil)
        #endif
    }

    #if os(iOS)
    override func backdropChanged() {
        if overlay.blend.image != nil || overlay.marks.image != nil || !selection.isEmpty { overlay.marks.setNeedsDisplay() }
    }

    private func _select(fresh: Bool) {
        if selection.isEmpty { tint.layer.contents = nil } else if fresh || tint.layer.contents == nil { overlay.marks.setNeedsDisplay() }
        _cut()
    }

    private func _cut() {
        guard let page = overlay.page else { return }
        let map = PageGeometry(page: page, zoom: overlay.zoom).toView
            .concatenating(CGAffineTransform(translationX: -overlay.origin.x, y: -overlay.origin.y))
        let path = CGMutablePath()
        path.addRects(selection.map { $0.applying(map) })
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        tint.frame = overlay.frame
        cut.setAffineTransform(.identity)
        cut.path = path
        CATransaction.commit()
    }

    private func _rescale(by ratio: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        tint.frame = overlay.frame
        cut.setAffineTransform(cut.affineTransform().scaledBy(x: ratio, y: ratio))
        CATransaction.commit()
    }

    private func _under(_ image: CGImage?) -> CGImage? {
        backdropChanged()
        return image.flatMap(theme.apply)
    }

    private func _compose(_ marks: CGImage?) -> CGImage? {
        let blend = overlay.blend.image
        let region = overlay.frame
        let scale = backingScale
        func place(_ image: CGImage?, in rect: CGRect) -> CIImage? {
            guard let image, rect.width > 0, rect.height > 0 else { return nil }
            return CIImage(cgImage: image).transformed(by: CGAffineTransform(
                a: rect.width * scale / CGFloat(image.width), b: 0,
                c: 0, d: rect.height * scale / CGFloat(image.height),
                tx: (rect.minX - region.minX) * scale, ty: (region.maxY - rect.maxY) * scale
            ))
        }
        let below = [place(thumbnail, in: bounds), place(detail.image, in: _detailFrame), overlay.under.image.map { CIImage(cgImage: $0) }]
            .compactMap(\.self)
            .reduce(CIImage.empty()) { $1.composited(over: $0) }
        let sheet = blend.map { _multiply(CIImage(cgImage: $0), over: below) } ?? below
        var result = theme.apply(sheet).composited(over: CIImage(color: CIColor(color: theme.paper)))
        if let marks { result = _multiply(CIImage(cgImage: marks), over: result) }
        _tint(result, extent: CGRect(x: 0, y: 0, width: (region.width * scale).rounded(), height: (region.height * scale).rounded()))
        guard let top = blend ?? marks else { return nil }
        let cover = [blend, marks].compactMap(\.self)
            .map { CIImage(cgImage: $0) }
            .reduce(CIImage.empty()) { $1.composited(over: $0) }
            .applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: 255)])
            .applyingFilter("CIColorClamp")
        let masked = result.applyingFilter("CIBlendWithAlphaMask", parameters: [
            kCIInputBackgroundImageKey: CIImage.empty(),
            kCIInputMaskImageKey: cover
        ])
        let extent = CGRect(x: 0, y: 0, width: top.width, height: top.height)
        return Theme.context.createCGImage(masked, from: extent, format: .BGRA8, colorSpace: renderSpace)
    }

    private func _tint(_ backdrop: CIImage, extent: CGRect) {
        guard !selection.isEmpty, !extent.isEmpty else { return tint.layer.contents = nil }
        let color = CIImage(color: CIColor(cgColor: PlatformColor.selectedTextBackground.light)).cropped(to: extent)
        tint.layer.contents = Theme.context.createCGImage(_multiply(color, over: backdrop), from: extent, format: .BGRA8, colorSpace: renderSpace)
        _cut()
    }

    private func _multiply(_ image: CIImage, over backdrop: CIImage) -> CIImage {
        image.applyingFilter("CIMultiplyBlendMode", parameters: [kCIInputBackgroundImageKey: backdrop])
    }
    #endif
}

private final class Ribbon: PlatformView {
    override init(frame frameRect: CGRect) {
        super.init(frame: frameRect)
        #if os(macOS)
        autoresizingMask = [.minXMargin, .minYMargin]
        #else
        autoresizingMask = [.flexibleLeftMargin, .flexibleBottomMargin]
        isOpaque = false
        isUserInteractionEnabled = false
        #endif
        isHidden = true
    }

    required init?(coder: NSCoder) {
        nil
    }

    #if os(macOS)
    override var isFlipped: Bool {
        true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
    #endif

    override func draw(_ dirtyRect: CGRect) {
        let path = PlatformBezierPath()
        path.move(to: CGPoint(x: 1, y: 1))
        for point in [CGPoint(x: 13, y: 1), CGPoint(x: 13, y: 18), CGPoint(x: 7, y: 15), CGPoint(x: 1, y: 18)] {
            path.line(to: point)
        }
        path.close()
        path.lineWidth = 2
        PlatformColor.white.setStroke()
        path.stroke()
        PlatformColor(srgbRed: 0xC5 / 255, green: 0x29 / 255, blue: 0x29 / 255, alpha: 1).setFill()
        path.fill()
    }
}

final class BitmapView: LayerView {
    var image: CGImage? {
        didSet {
            needsDisplay = true
            isHidden = image == nil
        }
    }

    var gravity = CALayerContentsGravity.resize

    #if os(iOS)
    var theme = Theme.day {
        didSet { if theme != oldValue { setNeedsDisplay() } }
    }
    #endif

    override init(frame frameRect: CGRect) {
        super.init(frame: frameRect)
        #if os(macOS)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        #else
        isUserInteractionEnabled = false
        #endif
        isHidden = true
    }

    required init?(coder: NSCoder) {
        nil
    }

    #if os(macOS)
    override var wantsUpdateLayer: Bool {
        true
    }

    override func updateLayer() {
        layer?.contents = image
        layer?.contentsGravity = gravity
    }
    #else
    override func display(_ layer: CALayer) {
        layer.contents = image.flatMap(theme.apply)
        layer.contentsGravity = gravity
        layer.contentsScale = backingScale
    }
    #endif
}
