import AppKit

@MainActor
final class Magnifier {
    static let level: CGFloat = 1.75
    private static let levels: ClosedRange<CGFloat> = 1.25 ... 4
    private static let area = CGSize(width: 240, height: 120)
    private static let reach: CGFloat = 20

    private unowned let view: DocumentView
    private var panel: NSPanel?
    private var spot = CGPoint.zero
    private var center = CGPoint.zero
    private var size = area
    private var grab: CGVector?
    private var pinch: (level: CGFloat, sum: CGFloat)?
    private var link: FrameLink?
    private var rendering = false
    private var stale = false

    init(_ view: DocumentView) {
        self.view = view
    }

    var isShown: Bool {
        panel != nil
    }

    func show(_ shown: Bool) {
        guard shown != isShown else { return }
        if shown { _open() } else { _close() }
        view.window?.invalidateCursorRects(for: view)
    }

    func refresh() {
        if isShown { _update() }
    }

    func press(_ event: NSEvent) -> Bool {
        guard isShown, let point = _point(event), _frame.contains(point) else { return false }
        grab = CGVector(dx: spot.x - point.x, dy: spot.y - point.y)
        return true
    }

    func drag(_ event: NSEvent) -> Bool {
        guard let grab, let point = _point(event) else { return false }
        spot = CGPoint(x: point.x + grab.dx, y: point.y + grab.dy)
        _update()
        if link == nil, _overhang != .zero {
            link = FrameLink(view) { [weak self] in self?._autoscroll() }
        }
        return true
    }

    func release() -> Bool {
        guard grab != nil else { return false }
        grab = nil
        _stopScroll()
        return true
    }

    func key(_ event: NSEvent) -> Bool {
        guard isShown, event.modifierFlags.isDisjoint(with: [.command, .control, .option]),
              let model = view.model else { return false }
        let step: CGFloat
        switch event.charactersIgnoringModifiers ?? "" {
        case "\u{1b}":
            model.magnifies = false
            return true
        case "+", "=": step = 0.25
        case "-", "_": step = -0.25
        default: return false
        }
        _setLevel(model.magnifierLevel + step)
        return true
    }

    func magnify(_ event: NSEvent) -> Bool {
        guard isShown, let model = view.model else { return false }
        if event.phase == .began {
            guard let point = _point(event), _frame.contains(point) else { return false }
            pinch = (model.magnifierLevel, 0)
            return true
        }
        guard var pinch else { return false }
        pinch.sum += event.magnification
        self.pinch = event.phase.contains(.ended) || event.phase.contains(.cancelled) ? nil : pinch
        _setLevel(pinch.level * (pinch.sum >= 0 ? 1 + pinch.sum : 1 / (1 - pinch.sum)))
        return true
    }

    private var _scroll: NSScrollView? {
        view.enclosingScrollView
    }

    private var _clip: CGRect? {
        _scroll?.contentView.frame
    }

    private var _level: CGFloat {
        view.model?.magnifierLevel ?? Self.level
    }

    private var _frame: CGRect {
        let level = _level
        return CGRect(
            x: center.x - size.width * level / 2,
            y: center.y - size.height * level / 2,
            width: size.width * level,
            height: size.height * level
        )
    }

    private var _overhang: CGVector {
        guard let clip = _clip else { return .zero }
        let inside = spot.clamped(in: clip)
        return CGVector(dx: spot.x - inside.x, dy: spot.y - inside.y)
    }

    private func _point(_ event: NSEvent) -> CGPoint? {
        _scroll?.convert(event.locationInWindow, from: nil)
    }

    private func _open() {
        guard let window = view.window, let clip = _clip else { return }
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.animationBehavior = .none
        panel.contentView = LensView()
        self.panel = panel
        spot = CGPoint(x: clip.midX, y: clip.midY)
        size = Self.area
        _update(animated: false)
        window.addChildWindow(panel, ordered: .above)
    }

    private func _close() {
        guard let panel else { return }
        self.panel = nil
        grab = nil
        pinch = nil
        _stopScroll()
        Task {
            await NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.25
                panel.animator().alphaValue = 0
            }
            panel.parent?.removeChildWindow(panel)
            panel.orderOut(nil)
        }
    }

    private func _setLevel(_ level: CGFloat) {
        view.model?.magnifierLevel = min(max(level, Self.levels.lowerBound), Self.levels.upperBound)
        _update(animated: false)
    }

    private func _update(animated: Bool = true) {
        guard let panel, let scroll = _scroll, let clip = _clip, let window = view.window else { return }
        spot = spot.clamped(in: clip.insetBy(dx: -Self.reach, dy: -Self.reach))
        let (x, next) = _fit(in: scroll)
        let resized = next != size
        center = CGPoint(x: x, y: spot.y)
        size = next
        let frame = window.convertToScreen(scroll.convert(_frame, to: nil))
        if animated, resized {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.1
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(frame, display: true)
            }
        } else {
            panel.setFrame(frame, display: true)
        }
        _render()
    }

    private func _fit(in scroll: NSScrollView) -> (CGFloat, CGSize) {
        let point = view.convert(spot, from: scroll)
        guard let editor = view.model?.editor, let index = PageLayout.frameIndex(at: point, frames: view.frames) else {
            return (spot.x, Self.area)
        }
        let frame = view.frames[index]
        guard let page = editor.doc.page(at: frame.index), let text = editor.textPage(at: frame.index), text.numberOfCharacters > 0 else {
            return (spot.x, Self.area)
        }
        let geometry = PageGeometry(page: page, zoom: view.zoom)
        let local = geometry.pagePoint(CGPoint(x: point.x - frame.rect.minX, y: point.y - frame.rect.minY))
        guard let line = text.selectionForLine(at: local), line.string?.isEmpty == false,
              case let bounds = line.bounds(for: text), bounds.contains(local)
        else {
            return (spot.x, size.width < 0.0001 || size.height < 0.0001 ? Self.area : size)
        }
        let region = scroll.convert(geometry.viewRect(bounds).offsetBy(dx: frame.rect.minX, dy: frame.rect.minY), from: view)
        let width = CGSize(width: max(region.width + 20, 50), height: Self.area.height)
        let half = region.width / 2
        let dx = spot.x - region.midX
        guard abs(dx) < half else { return (spot.x, width) }
        let edge = min(abs(spot.y - region.maxY), abs(spot.y - region.minY))
        let depth = edge / min(region.height / 4, half / 2)
        let power = depth < 0.125 ? 1 : 8 * min(depth, 1)
        let sign: CGFloat = dx > 0 ? 1 : dx < 0 ? -1 : 0
        return (region.midX + sign * half * abs(pow(abs(dx / half), power)), width)
    }

    private func _autoscroll() {
        guard let scroll = _scroll else { return _stopScroll() }
        let overhang = _overhang
        guard overhang != .zero else { return _stopScroll() }
        let step = { (value: CGFloat) in min(max(value / 7, -40), 40) }
        let clip = scroll.contentView
        let origin = clip.bounds.origin
        let target = CGPoint(x: origin.x + step(overhang.dx), y: origin.y + step(clip.isFlipped ? -overhang.dy : overhang.dy))
        clip.scroll(to: clip.constrainBoundsRect(CGRect(origin: target, size: clip.bounds.size)).origin)
        scroll.reflectScrolledClipView(clip)
    }

    private func _stopScroll() {
        link?.invalidate()
        link = nil
    }

    private func _render() {
        guard let lens = panel?.contentView as? LensView, let scroll = _scroll, let model = view.model, let file = model.file,
              let window = view.window else { return }
        guard !rendering else {
            stale = true
            return
        }
        let level = _level
        let scale = window.backingScaleFactor
        let middle = view.convert(center, from: scroll)
        let area = CGRect(
            x: (middle.x - size.width / 2).rounded(),
            y: (middle.y - size.height / 2).rounded(),
            width: size.width.rounded(.down),
            height: size.height.rounded(.down)
        )
        let pieces = PageLayout.intersectingFrames(view.frames, region: area).compactMap { frame -> (PageFrame, RenderRequest)? in
            let seen = frame.rect.intersection(area).offsetBy(dx: -frame.rect.minX, dy: -frame.rect.minY)
            let big = CGRect(x: seen.minX * level, y: seen.minY * level, width: seen.width * level, height: seen.height * level)
            let page = PageFrame(
                index: frame.index,
                rect: CGRect(x: 0, y: 0, width: frame.rect.width * level, height: frame.rect.height * level),
                row: .zero
            )
            guard var request = RenderRequest.detail(page: page, visible: big, bitmap: big.size, zoom: view.zoom * level, scale: scale)
            else { return nil }
            request.space = view.renderSpace
            return (frame, request)
        }
        rendering = true
        let requests = pieces.map(\.1)
        Task { [weak self] in
            let images = await Task.detached { requests.map { file.render($0) { false } } }.value
            guard let self else { return }
            rendering = false
            lens.show(_compose(pieces, images: images, area: area, level: level, scale: scale))
            panel?.invalidateShadow()
            if stale {
                stale = false
                _render()
            }
        }
    }

    private func _compose(
        _ pieces: [(PageFrame, RenderRequest)],
        images: [CGImage?],
        area: CGRect,
        level: CGFloat,
        scale: CGFloat
    ) -> CGImage? {
        let height = Int((area.height * level * scale).rounded())
        guard let context = CGContext.render(
            width: Int((area.width * level * scale).rounded()),
            height: height,
            space: view.renderSpace,
            alpha: true
        ) else { return nil }
        for ((frame, request), image) in zip(pieces, images) {
            guard let image else { continue }
            let rect = request.rect
            let x = (frame.rect.minX - area.minX) * level + rect.minX
            let y = (frame.rect.minY - area.minY) * level + rect.minY
            let target = CGRect(
                x: x * scale,
                y: CGFloat(height) - (y + rect.height) * scale,
                width: rect.width * scale,
                height: rect.height * scale
            )
            context.draw(image, in: target)
            guard let overlay = view.overlay(on: frame.index), let page = overlay.page else { continue }
            context.saveGState()
            context.translateBy(x: target.minX, y: target.minY)
            let local = CGRect(x: rect.minX / level, y: rect.minY / level, width: rect.width / level, height: rect.height / level)
            overlay.drawAll(page, over: local, scale: level * scale, height: target.height, in: context)
            context.restoreGState()
        }
        return context.makeImage()
    }
}

private final class LensView: NSView {
    private let content = BitmapView()
    private let ring = LensRing()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 7.5
        layer?.masksToBounds = true
        content.gravity = .center
        for view in [content, ring] {
            view.autoresizingMask = [.width, .height]
            addSubview(view)
        }
    }

    required init?(coder: NSCoder) {
        nil
    }

    override var wantsUpdateLayer: Bool {
        true
    }

    override func updateLayer() {
        layer?.backgroundColor = Theme.current.gap.cgColor
    }

    func show(_ image: CGImage?) {
        content.contentFilters = Theme.current.filters
        content.image = image
        needsDisplay = true
    }
}

private final class LensRing: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 2.5, dy: 2.5), xRadius: 5, yRadius: 5)
        NSColor.black.setStroke()
        path.lineWidth = 5
        path.stroke()
        NSColor(srgbRed: 238 / 255, green: 237 / 255, blue: 242 / 255, alpha: 1).setStroke()
        path.lineWidth = 3
        path.stroke()
    }
}

extension NSCursor {
    @MainActor static let invisible = NSCursor(
        image: NSImage(size: NSSize(width: 1, height: 1), flipped: false) { _ in true },
        hotSpot: .zero
    )
}
