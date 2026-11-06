#if os(macOS)
import AppKit

final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposedBounds)
        guard let size = documentView?.frame.size, rect.width > 0 else { return rect }
        let scale = window?.backingScaleFactor ?? 2
        let zoom = frame.width / rect.width
        let inset = contentInsets
        let width = rect.width - (inset.left + inset.right) / zoom
        let height = rect.height - (inset.top + inset.bottom) / zoom
        if width > size.width {
            rect.origin.x = (((size.width - width) / 2 - inset.left / zoom) * scale).rounded() / scale
        }
        if height > size.height {
            rect.origin.y = (((size.height - height) / 2 - inset.top / zoom) * scale).rounded() / scale
        }
        return rect
    }
}

final class DocumentScrollView: NSScrollView {
    let settleDelay: CFTimeInterval = 0.25
    private(set) var isLiveMagnifying = false
    private(set) var isDragging = false
    private(set) var isDecelerating = false
    private var isAdjusting = false
    private var wheelMonitor: Any?
    private var zoom: (animation: ZoomAnimation, start: CFTimeInterval, done: () -> Void)?
    private var zoomLink: FrameLink?
    private var zoomDeadline: Timer?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        contentView = CenteringClipView()
        allowsMagnification = true
        hasVerticalScroller = true
        hasHorizontalScroller = true
        autohidesScrollers = true
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(_beginLiveMagnify), name: NSScrollView.willStartLiveMagnifyNotification, object: self)
        center.addObserver(self, selector: #selector(_endLiveMagnify), name: NSScrollView.didEndLiveMagnifyNotification, object: self)
        center.addObserver(self, selector: #selector(_endLiveScroll), name: NSScrollView.didEndLiveScrollNotification, object: self)
    }

    required init?(coder: NSCoder) {
        nil
    }

    var _area: CGSize {
        contentSize
    }

    var _insets: NSEdgeInsets {
        contentInsets
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let wheelMonitor { NSEvent.removeMonitor(wheelMonitor) }
        wheelMonitor = window == nil ? nil : NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            self?._wheel(event) ?? event
        }
    }

    private func _wheel(_ event: NSEvent) -> NSEvent? {
        guard event.window === window, bounds.contains(convert(event.locationInWindow, from: nil)) else { return event }
        switch event.phase {
        case .began:
            isDragging = true
            host?.dragStarted()
        case .ended, .cancelled:
            isDragging = false
        default:
            break
        }
        switch event.momentumPhase {
        case .began:
            isDecelerating = true
        case .ended, .cancelled:
            isDecelerating = false
        default:
            break
        }
        return host?.turnPage(with: event) == true ? nil : event
    }

    var isAnimatingZoom: Bool {
        zoom != nil
    }

    func adjust(_ body: () -> Void) {
        isAdjusting = true
        body()
        isAdjusting = false
    }

    func animate(_ animation: ZoomAnimation, done: @escaping () -> Void) {
        _stopZoom()
        zoom = (animation, CACurrentMediaTime(), done)
        guard animation.duration > 0 else { return _advanceZoom(progress: 1) }
        zoomLink = FrameLink(self) { [weak self] in self?._stepZoom() }
        let deadline = Timer(timeInterval: animation.duration + 0.1, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?._advanceZoom(progress: 1)
            }
        }
        RunLoop.main.add(deadline, forMode: .common)
        zoomDeadline = deadline
    }

    private func _stepZoom() {
        guard let zoom else { return }
        _advanceZoom(progress: min(1, (CACurrentMediaTime() - zoom.start) / zoom.animation.duration))
    }

    private func _advanceZoom(progress: CGFloat) {
        guard let zoom else { return }
        let step = zoom.animation.step(progress)
        adjust {
            magnification = step.magnification
            scrollClip(to: step.origin)
        }
        guard progress >= 1 else { return }
        _stopZoom()
        zoom.done()
    }

    private func _stopZoom() {
        zoomLink?.invalidate()
        zoomLink = nil
        zoomDeadline?.invalidate()
        zoomDeadline = nil
        zoom = nil
    }

    var clip: CGRect {
        contentView.bounds
    }

    var documentSize: CGSize {
        get { documentView?.frame.size ?? .zero }
        set { documentView?.setFrameSize(newValue) }
    }

    func reveal(_ rect: CGRect) {
        documentView?.scrollToVisible(rect)
    }

    override func scroll(_ clipView: NSClipView, to point: NSPoint) {
        guard isAdjusting else { return super.scroll(clipView, to: point) }
        clipView.setBoundsOrigin(point)
    }

    override func reflectScrolledClipView(_ clipView: NSClipView) {
        super.reflectScrolledClipView(clipView)
        host?.viewportChanged()
    }

    override func tile() {
        super.tile()
        host?.viewportChanged()
    }

    override func smartMagnify(with event: NSEvent) {
        host?.smartMagnify(at: contentView.convert(event.locationInWindow, from: nil))
    }

    @objc private func _beginLiveMagnify() {
        isLiveMagnifying = true
        host?.magnifyStarted()
    }

    @objc private func _endLiveMagnify() {
        isLiveMagnifying = false
        host?.magnifyEnded()
    }

    @objc private func _endLiveScroll() {
        isDragging = false
        isDecelerating = false
        host?.viewportChanged()
    }
}
#endif
