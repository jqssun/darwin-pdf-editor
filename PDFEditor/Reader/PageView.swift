import QuartzCore
#if os(macOS)
import AppKit
#else
import UIKit
#endif

class PageTile: PlatformView {
    var thumbnail: CGImage? {
        didSet { if thumbnail !== oldValue { _showThumbnail() } }
    }

    var theme = Theme.day {
        didSet { if theme != oldValue { _themed() } }
    }

    let sheet = LayerView()
    let base = BitmapView()

    override init(frame frameRect: CGRect) {
        super.init(frame: frameRect)
        _setUp()
        fill(sheet)
        sheet.fill(base)
    }

    required init?(coder: NSCoder) {
        nil
    }

    func _style(_ layer: CALayer) {
        layer.backgroundColor = theme.paper.cgColor
        layer.borderWidth = 1
        layer.borderColor = theme.edge.cgColor
    }

    @objc dynamic func _showThumbnail() {
        base.image = thumbnail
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

    override var thumbnail: CGImage? {
        didSet { if thumbnail !== oldValue { _backdropChanged() } }
    }

    private(set) var detailKey: RenderKey?
    private(set) var detailImage: CGImage?
    let overlay = AnnotationOverlay()
    let detail = BitmapView()
    private let ribbon = Ribbon()
    private var detailRect: CGRect = .zero
    private var exposed: CGRect = .zero
    private(set) var zoom: CGFloat = 1
    #if os(iOS)
    var selection: [CGRect] = [] {
        didSet { if selection != oldValue { _select(fresh: oldValue.isEmpty) } }
    }

    let backdrop = PageBackdrop()
    #endif

    override init(frame frameRect: CGRect) {
        super.init(frame: frameRect)
        sheet.addSubview(detail)
        sheet.addSubview(overlay.under)
        sheet.addSubview(overlay.blend)
        addSubview(overlay.marks)
        addSubview(overlay)
        addSubview(overlay.decor)
        ribbon.frame = CGRect(x: bounds.maxX - 10 - 14, y: 10, width: 14, height: 20)
        addSubview(ribbon)
        _setUpLayers()
    }

    required init?(coder: NSCoder) {
        nil
    }

    func place(_ rect: CGRect, zoom: CGFloat) {
        frame = rect
        if zoom != self.zoom {
            overlay.rescale(by: zoom / self.zoom)
            _rescaled(by: zoom / self.zoom)
        }
        self.zoom = zoom
        overlay.under.zoom = zoom
        overlay.marks.zoom = zoom
        overlay.decor.zoom = zoom
        expose(exposed)
        _layoutDetail()
    }

    func expose(_ rect: CGRect) {
        let shown = rect.intersection(bounds)
        exposed = shown.isNull ? .zero : _align(shown)
        overlay.show(exposed, origin: exposed.origin, zoom: zoom)
    }

    func exposes(_ rect: CGRect) -> Bool {
        exposed.insetBy(dx: -1, dy: -1).contains(rect.intersection(bounds))
    }

    func setDetail(_ image: CGImage, key: RenderKey, rect: CGRect) {
        detailImage = image
        _showDetail()
        detailKey = key
        detailRect = CGRect(x: rect.minX / zoom, y: rect.minY / zoom, width: rect.width / zoom, height: rect.height / zoom)
        _layoutDetail()
        _backdropChanged()
    }

    func detailCovers(_ rect: CGRect, zoomMillis: Int, scaleTag: Int) -> Bool {
        guard case let .detail(_, keyZoom, keyScale, _) = detailKey, keyZoom == zoomMillis, keyScale == scaleTag else { return false }
        return detailFrame.insetBy(dx: -1, dy: -1).contains(rect)
    }

    func reset() {
        thumbnail = nil
        detailImage = nil
        _showDetail()
        overlay.page = nil
        accessory = nil
        marked = false
        detailKey = nil
        detailRect = .zero
        _cleared()
        expose(.zero)
    }

    var detailFrame: CGRect {
        CGRect(x: detailRect.minX * zoom, y: detailRect.minY * zoom, width: detailRect.width * zoom, height: detailRect.height * zoom)
    }

    private func _layoutDetail() {
        detail.frame = detailFrame
    }
}

private final class Ribbon: LayerView {
    override init(frame frameRect: CGRect) {
        super.init(frame: frameRect)
        #if os(macOS)
        autoresizingMask = .minXMargin
        #else
        autoresizingMask = .flexibleLeftMargin
        #endif
        isHidden = true
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func draw(_ dirtyRect: CGRect) {
        guard let context = CGContext.current else { return }
        let path = CGMutablePath()
        path.addLines(between: [(1, 1), (13, 1), (13, 18), (7, 15), (1, 18)].map { CGPoint(x: $0, y: $1) })
        path.closeSubpath()
        context.addPath(path)
        context.setLineWidth(2)
        context.setStrokeColor(CGColor(gray: 1, alpha: 1))
        context.strokePath()
        context.addPath(path)
        context.setFillColor(CGColor(srgbRed: 0xC5 / 255, green: 0x29 / 255, blue: 0x29 / 255, alpha: 1))
        context.fillPath()
    }
}

final class BitmapView: LayerView {
    var image: CGImage? {
        didSet {
            isHidden = image == nil
            _refresh()
        }
    }

    var gravity = CALayerContentsGravity.resize

    override init(frame frameRect: CGRect) {
        super.init(frame: frameRect)
        isHidden = true
    }

    required init?(coder: NSCoder) {
        nil
    }
}
