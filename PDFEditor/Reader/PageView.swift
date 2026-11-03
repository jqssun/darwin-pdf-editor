import AppKit

class PageTile: NSView {
    var thumbnail: CGImage? {
        didSet {
            if thumbnail !== oldValue { needsDisplay = true }
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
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
        layer.backgroundColor = NSColor.white.cgColor
        layer.contents = thumbnail
        layer.contentsGravity = .resize
        layer.borderWidth = 1
        layer.borderColor = NSColor.separatorColor.cgColor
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

    private(set) var detailKey: RenderKey?
    let overlay = AnnotationOverlay()
    private let detail = BitmapView()
    private var detailRect: CGRect = .zero
    private var exposed: CGRect = .zero
    private var zoom: CGFloat = 1

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(detail)
        addSubview(overlay.blend)
        addSubview(overlay)
    }

    required init?(coder: NSCoder) {
        nil
    }

    func place(_ rect: CGRect, zoom: CGFloat) {
        frame = rect
        self.zoom = zoom
        overlay.zoom = zoom
        expose(exposed)
        _layoutDetail()
    }

    func expose(_ rect: CGRect) {
        let shown = rect.intersection(bounds)
        exposed = shown.isNull ? .zero : shown
        let flipped = CGRect(x: exposed.minX, y: bounds.height - exposed.maxY, width: exposed.width, height: exposed.height)
        guard overlay.frame != flipped else { return }
        overlay.frame = flipped
        overlay.blend.frame = flipped
        overlay.origin = exposed.origin
        overlay.needsDisplay = true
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
        detailKey = nil
        detailRect = .zero
        expose(.zero)
    }

    private func _layoutDetail() {
        let width = detailRect.width * zoom
        let height = detailRect.height * zoom
        detail.frame = CGRect(x: detailRect.minX * zoom, y: bounds.height - detailRect.minY * zoom - height, width: width, height: height)
    }
}

private final class BitmapView: NSView {
    var image: CGImage? {
        didSet {
            needsDisplay = true
            isHidden = image == nil
        }
    }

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
        layer?.contentsGravity = .resize
    }
}
