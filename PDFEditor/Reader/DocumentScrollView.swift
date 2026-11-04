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
    var onViewportChange: (() -> Void)?
    var onMagnifyStart: (() -> Void)?
    var onMagnifyEnd: (() -> Void)?
    var onSmartMagnify: ((CGPoint) -> Void)?
    var onDragStart: (() -> Void)?
    var onMoveEnd: (() -> Void)?
    var onWheel: ((NSEvent) -> Bool)?
    var isAdjusting = false
    private(set) var isLiveMagnifying = false
    private(set) var isDragging = false
    private(set) var isDecelerating = false
    private var wheelMonitor: Any?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        contentView = CenteringClipView()
        allowsMagnification = true
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(_beginLiveMagnify), name: NSScrollView.willStartLiveMagnifyNotification, object: self)
        center.addObserver(self, selector: #selector(_endLiveMagnify), name: NSScrollView.didEndLiveMagnifyNotification, object: self)
        center.addObserver(self, selector: #selector(_endLiveScroll), name: NSScrollView.didEndLiveScrollNotification, object: self)
    }

    required init?(coder: NSCoder) {
        nil
    }

    var visibleSize: CGSize {
        let inset = contentInsets
        return CGSize(width: contentSize.width - inset.left - inset.right, height: contentSize.height - inset.top - inset.bottom)
    }

    var viewport: CGRect {
        let clip = contentView.bounds
        return CGRect(
            x: clip.minX + contentInsets.left / magnification,
            y: clip.minY + contentInsets.top / magnification,
            width: visibleSize.width / magnification,
            height: visibleSize.height / magnification
        )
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
            onDragStart?()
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
        return onWheel?(event) == true ? nil : event
    }

    override func scroll(_ clipView: NSClipView, to point: NSPoint) {
        guard isAdjusting else { return super.scroll(clipView, to: point) }
        clipView.setBoundsOrigin(point)
    }

    override func reflectScrolledClipView(_ clipView: NSClipView) {
        super.reflectScrolledClipView(clipView)
        onViewportChange?()
    }

    override func tile() {
        super.tile()
        onViewportChange?()
    }

    override func smartMagnify(with event: NSEvent) {
        onSmartMagnify?(contentView.convert(event.locationInWindow, from: nil))
    }

    @objc private func _beginLiveMagnify() {
        isLiveMagnifying = true
        onMagnifyStart?()
    }

    @objc private func _endLiveMagnify() {
        isLiveMagnifying = false
        onMagnifyEnd?()
    }

    @objc private func _endLiveScroll() {
        isDragging = false
        isDecelerating = false
        onMoveEnd?()
    }
}

extension DocumentScrollView {
    static func reader() -> DocumentScrollView {
        let scroll = DocumentScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.backgroundColor = Theme.current.gap
        let document = DocumentView(frame: .zero)
        scroll.documentView = document
        scroll.onViewportChange = { [weak document] in
            document?.viewportChanged()
        }
        scroll.onMagnifyStart = { [weak document] in
            document?.model?.cancelFit()
        }
        scroll.onMagnifyEnd = { [weak document] in
            document?.magnifyEnded()
        }
        scroll.onSmartMagnify = { [weak document] point in
            document?.smartMagnify(at: point)
        }
        scroll.onDragStart = { [weak document] in
            document?.dragStarted()
        }
        scroll.onMoveEnd = { [weak document] in
            document?.viewportChanged()
        }
        scroll.onWheel = { [weak document] in
            document?.turnPage(with: $0) == true
        }
        return scroll
    }
}
