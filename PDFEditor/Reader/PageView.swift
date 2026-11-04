import AppKit

class PageTile: NSView {
    var thumbnail: CGImage? {
        get { base.image }
        set { if newValue !== base.image { base.image = newValue } }
    }

    var theme = Theme.day {
        didSet {
            guard theme != oldValue else { return }
            sheet.contentFilters = theme.filters
            needsDisplay = true
        }
    }

    let sheet = NSView()
    private let base = BitmapView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        sheet.wantsLayer = true
        for view in [sheet, base] {
            view.frame = bounds
            view.autoresizingMask = [.width, .height]
        }
        addSubview(sheet)
        sheet.addSubview(base)
    }

    required init?(coder: NSCoder) {
        nil
    }

    override var wantsUpdateLayer: Bool {
        true
    }

    override var isOpaque: Bool {
        true
    }

    override func updateLayer() {
        guard let layer else { return }
        layer.backgroundColor = theme.paper.cgColor
        layer.borderWidth = 1
        layer.borderColor = theme.edge.cgColor
    }
}

final class PageView: PageTile {
    var accessory: NSView? {
        didSet {
            guard accessory !== oldValue else { return }
            if let oldValue {
                let focused = (window?.firstResponder as? NSView)?.isDescendant(of: oldValue) == true
                oldValue.removeFromSuperview()
                if focused { window?.makeFirstResponder(superview) }
            }
            if let accessory {
                accessory.frame = bounds
                accessory.autoresizingMask = [.width, .height]
                addSubview(accessory)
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

    override var theme: Theme {
        didSet { overlay.contentFilters = theme.filters }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        sheet.addSubview(detail)
        sheet.addSubview(overlay.under)
        sheet.addSubview(overlay.blend)
        addSubview(overlay.marks)
        addSubview(overlay)
        addSubview(overlay.decor)
        ribbon.frame = CGRect(x: bounds.maxX - 10 - 14, y: bounds.maxY - 10 - 20, width: 14, height: 20)
        addSubview(ribbon)
    }

    required init?(coder: NSCoder) {
        nil
    }

    func place(_ rect: CGRect, zoom: CGFloat) {
        frame = rect
        if zoom != self.zoom { overlay.rescale(by: zoom / self.zoom) }
        self.zoom = zoom
        for view in [overlay.under, overlay.marks, overlay.decor] {
            view.frame = bounds
            view.zoom = zoom
        }
        expose(exposed)
        _layoutDetail()
    }

    func expose(_ rect: CGRect) {
        let shown = rect.intersection(bounds)
        let frame = shown.isNull ? .zero : backingAlignedRect(_flip(shown), options: .alignAllEdgesOutward)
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
    }

    func detailCovers(_ rect: CGRect, zoomMillis: Int, scaleTag: Int) -> Bool {
        guard case let .detail(_, keyZoom, keyScale, _) = detailKey, keyZoom == zoomMillis, keyScale == scaleTag else { return false }
        let shown = CGRect(
            x: detailRect.minX * zoom,
            y: detailRect.minY * zoom,
            width: detailRect.width * zoom,
            height: detailRect.height * zoom
        )
        return shown.insetBy(dx: -1, dy: -1).contains(rect)
    }

    func reset() {
        thumbnail = nil
        detail.image = nil
        overlay.page = nil
        accessory = nil
        marked = false
        detailKey = nil
        detailRect = .zero
        expose(.zero)
    }

    private func _flip(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: bounds.height - rect.maxY, width: rect.width, height: rect.height)
    }

    private func _layoutDetail() {
        let width = detailRect.width * zoom
        let height = detailRect.height * zoom
        detail.frame = CGRect(x: detailRect.minX * zoom, y: bounds.height - detailRect.minY * zoom - height, width: width, height: height)
    }
}

private final class Ribbon: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        autoresizingMask = [.minXMargin, .minYMargin]
        isHidden = true
    }

    required init?(coder: NSCoder) {
        nil
    }

    override var isFlipped: Bool {
        true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath()
        path.move(to: CGPoint(x: 1, y: 1))
        for point in [CGPoint(x: 13, y: 1), CGPoint(x: 13, y: 18), CGPoint(x: 7, y: 15), CGPoint(x: 1, y: 18)] {
            path.line(to: point)
        }
        path.close()
        path.lineWidth = 2
        NSColor.white.setStroke()
        path.stroke()
        NSColor(srgbRed: 0xC5 / 255, green: 0x29 / 255, blue: 0x29 / 255, alpha: 1).setFill()
        path.fill()
    }
}

final class BitmapView: NSView {
    var image: CGImage? {
        didSet {
            needsDisplay = true
            isHidden = image == nil
        }
    }

    var gravity = CALayerContentsGravity.resize

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        isHidden = true
    }

    required init?(coder: NSCoder) {
        nil
    }

    override var wantsUpdateLayer: Bool {
        true
    }

    override func updateLayer() {
        layer?.contents = image
        layer?.contentsGravity = gravity
    }
}
