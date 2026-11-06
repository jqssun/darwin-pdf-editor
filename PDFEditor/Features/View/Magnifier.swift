import QuartzCore
#if os(macOS)
import AppKit
#else
import UIKit
#endif

@MainActor
final class Magnifier {
    static let level: CGFloat = 1.75
    private static let levels: ClosedRange<CGFloat> = 1.25 ... 4
    private static let area = CGSize(width: 240, height: 120)
    private static let reach: CGFloat = 20

    private unowned let view: DocumentView
    #if os(macOS)
    private var panel: NSPanel?
    #else
    private var lens: LensView?
    #endif
    private var spot = CGPoint.zero
    private var center = CGPoint.zero
    private var size = area
    private var grab: CGVector?
    private var pinch: (level: CGFloat, sum: CGFloat)?
    private var link: FrameLink?
    private let pass = Offload()

    init(_ view: DocumentView) {
        self.view = view
    }

    var isShown: Bool {
        _lens != nil
    }

    func show(_ shown: Bool) {
        guard shown != isShown else { return }
        if shown { _open() } else { _close() }
        view.cursorChanged()
    }

    func refresh() {
        if isShown { _update() }
    }

    func release() -> Bool {
        guard grab != nil else { return false }
        grab = nil
        _stopScroll()
        return true
    }

    func key(_ command: KeyCommand?, _ characters: String, modifiers: KeyModifiers) -> Bool {
        guard isShown, modifiers.isDisjoint(with: [.command, .control, .option]), let model = view.model else { return false }
        if command == .cancel {
            model.magnifies = false
            return true
        }
        let step: CGFloat
        switch characters {
        case "+", "=": step = 0.25
        case "-", "_": step = -0.25
        default: return false
        }
        _setLevel(model.magnifierLevel + step)
        return true
    }

    private var _lens: LensView? {
        #if os(macOS)
        return panel?.contentView as? LensView
        #else
        return lens
        #endif
    }

    private var _space: PlatformView? {
        #if os(macOS)
        return view.scroller
        #else
        return view.window
        #endif
    }

    private var _clip: CGRect? {
        #if os(macOS)
        return view.scroller?.contentView.frame
        #else
        return view.scroller.map { $0.convert($0.bounds, to: nil) }
        #endif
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

    private func _press(at point: CGPoint) -> Bool {
        guard isShown, _frame.contains(point) else { return false }
        grab = CGVector(dx: spot.x - point.x, dy: spot.y - point.y)
        return true
    }

    private func _drag(to point: CGPoint) -> Bool {
        guard let grab else { return false }
        spot = CGPoint(x: point.x + grab.dx, y: point.y + grab.dy)
        _update()
        if link == nil, _overhang != .zero {
            link = FrameLink(view) { [weak self] in self?._autoscroll() }
        }
        return true
    }

    private func _start(in clip: CGRect) {
        spot = CGPoint(x: clip.midX, y: clip.midY)
        size = Self.area
        _update(animated: false)
    }

    private func _closed() {
        grab = nil
        pinch = nil
        _stopScroll()
    }

    private func _setLevel(_ level: CGFloat) {
        view.model?.magnifierLevel = min(max(level, Self.levels.lowerBound), Self.levels.upperBound)
        _update(animated: false)
    }

    private func _update(animated: Bool = true) {
        guard isShown, let space = _space, let clip = _clip, view.window != nil else { return }
        spot = spot.clamped(in: clip.insetBy(dx: -Self.reach, dy: -Self.reach))
        let (x, next) = _fit(in: space)
        let resized = next != size
        center = CGPoint(x: x, y: spot.y)
        size = next
        _place(animated: animated && resized)
        _render()
    }

    private func _fit(in space: PlatformView) -> (CGFloat, CGSize) {
        let point = view.convert(spot, from: space)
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
        let region = space.convert(geometry.viewRect(bounds).offsetBy(dx: frame.rect.minX, dy: frame.rect.minY), from: view)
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
        guard let scroll = view.scroller else { return _stopScroll() }
        let overhang = _overhang
        guard overhang != .zero else { return _stopScroll() }
        let step = { (value: CGFloat) in min(max(value / 7, -40), 40) }
        let origin = scroll.clip.origin
        #if os(macOS)
        let dy = scroll.contentView.isFlipped ? -overhang.dy : overhang.dy
        #else
        let dy = overhang.dy
        #endif
        scroll.scrollClip(to: CGPoint(x: origin.x + step(overhang.dx), y: origin.y + step(dy)))
    }

    private func _stopScroll() {
        link?.invalidate()
        link = nil
    }

    private func _render() {
        guard let lens = _lens, let space = _space, let model = view.model, let file = model.file, view.window != nil else { return }
        let level = _level
        let scale = view.backingScale
        let middle = view.convert(center, from: space)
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
        let requests = pieces.map(\.1)
        pass.run({ requests.map { file.render($0) { false } } }) { [weak self] images in
            guard let self else { return }
            lens.show(_compose(pieces, images: images, area: area, level: level, scale: scale))
            #if os(macOS)
            panel?.invalidateShadow()
            #endif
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
        _tone(context)
        return context.makeImage()
    }
}

#if os(macOS)
extension Magnifier {
    func press(_ event: NSEvent) -> Bool {
        _point(event).map(_press) ?? false
    }

    func drag(_ event: NSEvent) -> Bool {
        _point(event).map(_drag) ?? false
    }

    func key(_ event: NSEvent) -> Bool {
        let modifiers = KeyModifiers(event.modifierFlags)
        return isShown && KeyBindings.claim(event) { self.key($0, "", modifiers: modifiers) } text: {
            self.key(nil, $0, modifiers: modifiers)
        }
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

    private func _point(_ event: NSEvent) -> CGPoint? {
        _space?.convert(event.locationInWindow, from: nil)
    }

    private func _tone(_ context: CGContext) {}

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
        _start(in: clip)
        window.addChildWindow(panel, ordered: .above)
    }

    private func _close() {
        guard let panel else { return }
        self.panel = nil
        _closed()
        Task {
            await NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.25
                panel.animator().alphaValue = 0
            }
            panel.parent?.removeChildWindow(panel)
            panel.orderOut(nil)
        }
    }

    private func _place(animated: Bool) {
        guard let panel, let space = _space, let window = view.window else { return }
        let frame = window.convertToScreen(space.convert(_frame, to: nil))
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.1
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(frame, display: true)
            }
        } else {
            panel.setFrame(frame, display: true)
        }
    }
}

extension LensView {
    private var _host: NSView {
        self
    }

    private func _setUp() {
        wantsLayer = true
        layer?.cornerRadius = 7.5
        layer?.masksToBounds = true
    }

    override var wantsUpdateLayer: Bool {
        true
    }

    override func updateLayer() {
        layer?.backgroundColor = Theme.current.gap.cgColor
    }
}
#else
extension Magnifier {
    func key(_ key: UIKey) -> Bool {
        self.key(KeyCommand(key), key.charactersIgnoringModifiers, modifiers: KeyModifiers(key.modifierFlags))
    }

    fileprivate func pan(_ gesture: UIPanGestureRecognizer) {
        guard let space = _space else { return }
        let point = gesture.location(in: space)
        switch gesture.state {
        case .began: _ = _press(at: point)
        case .changed: _ = _drag(to: point)
        default: _ = release()
        }
    }

    fileprivate func pinch(_ gesture: UIPinchGestureRecognizer) {
        guard let model = view.model else { return }
        switch gesture.state {
        case .began:
            pinch = (model.magnifierLevel, 0)
        case .changed:
            if let pinch { _setLevel(pinch.level * gesture.scale) }
        default:
            pinch = nil
        }
    }

    private func _tone(_ context: CGContext) {
        Theme.current.apply(to: context)
    }

    private func _open() {
        guard let space = _space, let clip = _clip else { return }
        let lens = LensView()
        lens.owner = self
        space.addSubview(lens)
        self.lens = lens
        _start(in: clip)
    }

    private func _close() {
        guard let lens else { return }
        self.lens = nil
        _closed()
        UIView.animate(withDuration: 0.25, animations: { lens.alpha = 0 }, completion: { _ in lens.removeFromSuperview() })
    }

    private func _place(animated: Bool) {
        guard let lens else { return }
        let frame = _frame
        guard animated else { return lens.frame = frame }
        UIView.animate(withDuration: 0.1, delay: 0, options: .curveEaseOut) { lens.frame = frame }
    }
}

extension LensView {
    private var _host: UIView {
        clip
    }

    private func _setUp() {
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.3
        layer.shadowRadius = 8
        layer.shadowOffset = CGSize(width: 0, height: 3)
        clip.layer.cornerRadius = 7.5
        clip.layer.masksToBounds = true
        fill(clip)
        addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(_pan(_:))))
        addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(_pinch(_:))))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.shadowPath = CGPath(roundedRect: bounds, cornerWidth: 7.5, cornerHeight: 7.5, transform: nil)
    }

    @objc private func _pan(_ gesture: UIPanGestureRecognizer) {
        owner?.pan(gesture)
    }

    @objc private func _pinch(_ gesture: UIPinchGestureRecognizer) {
        owner?.pinch(gesture)
    }
}
#endif

private final class LensView: PlatformView {
    private let content = BitmapView()
    private let ring = LensRing()
    #if os(iOS)
    private let clip = UIView()
    weak var owner: Magnifier?
    #endif

    override init(frame frameRect: CGRect) {
        super.init(frame: frameRect)
        _setUp()
        content.gravity = .center
        _host.fill(content)
        _host.fill(ring)
    }

    required init?(coder: NSCoder) {
        nil
    }

    func show(_ image: CGImage?) {
        #if os(macOS)
        content.contentFilters = Theme.current.filters
        needsDisplay = true
        #else
        clip.backgroundColor = Theme.current.gap
        #endif
        content.image = image
    }
}

private final class LensRing: PlatformView {
    #if os(iOS)
    override init(frame frameRect: CGRect) {
        super.init(frame: frameRect)
        isOpaque = false
        isUserInteractionEnabled = false
        contentMode = .redraw
    }

    required init?(coder: NSCoder) {
        nil
    }
    #endif

    override func draw(_ dirtyRect: CGRect) {
        guard let context = CGContext.current else { return }
        let path = CGPath(roundedRect: bounds.insetBy(dx: 2.5, dy: 2.5), cornerWidth: 5, cornerHeight: 5, transform: nil)
        context.addPath(path)
        context.setLineWidth(5)
        context.setStrokeColor(CGColor(gray: 0, alpha: 1))
        context.strokePath()
        context.addPath(path)
        context.setLineWidth(3)
        context.setStrokeColor(CGColor(srgbRed: 238 / 255, green: 237 / 255, blue: 242 / 255, alpha: 1))
        context.strokePath()
    }
}

#if os(macOS)
extension NSCursor {
    @MainActor static let invisible = NSCursor(
        image: NSImage(size: NSSize(width: 1, height: 1), flipped: false) { _ in true },
        hotSpot: .zero
    )
}
#endif
