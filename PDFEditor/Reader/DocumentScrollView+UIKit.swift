#if os(iOS)
import UIKit

final class DocumentScrollView: UIScrollView, UIScrollViewDelegate {
    var onViewportChange: (() -> Void)?
    var onMagnifyStart: (() -> Void)?
    var onMagnifyEnd: (() -> Void)?
    var onDragStart: (() -> Void)?
    var onMoveEnd: (() -> Void)?
    var onSwipe: ((CGVector) -> Bool)?
    var isAdjusting = false
    let lineScroll: CGFloat = 10
    private(set) var isLiveMagnifying = false
    private var size = CGSize.zero

    var documentView: UIView? {
        didSet {
            guard documentView !== oldValue else { return }
            oldValue?.removeFromSuperview()
            if let documentView { addSubview(documentView) }
            _center()
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
        alwaysBounceVertical = true
        panGestureRecognizer.allowedTouchTypes = [UITouch.TouchType.direct.rawValue as NSNumber]
    }

    required init?(coder: NSCoder) {
        nil
    }

    var _area: CGSize {
        bounds.size
    }

    var _insets: UIEdgeInsets {
        var inset = adjustedContentInset
        inset.bottom -= contentInset.bottom
        return inset
    }

    func avoid(_ keyboard: CGRect) {
        guard let screen = window?.screen else { return }
        let room = max(0, bounds.intersection(convert(keyboard, from: screen.coordinateSpace)).height - _insets.bottom)
        contentInset.bottom = room
        verticalScrollIndicatorInsets.bottom = room
    }

    var magnification: CGFloat {
        get { zoomScale }
        set {
            zoomScale = newValue
            _center()
        }
    }

    var minMagnification: CGFloat {
        get { minimumZoomScale }
        set { minimumZoomScale = newValue }
    }

    var maxMagnification: CGFloat {
        get { maximumZoomScale }
        set { maximumZoomScale = newValue }
    }

    var clip: CGRect {
        let origin = _origin
        return CGRect(
            x: (contentOffset.x - origin.x) / zoomScale,
            y: (contentOffset.y - origin.y) / zoomScale,
            width: bounds.width / zoomScale,
            height: bounds.height / zoomScale
        )
    }

    func scrollClip(to origin: CGPoint) {
        let base = _origin
        let inset = adjustedContentInset
        let x = base.x + origin.x * zoomScale
        let y = base.y + origin.y * zoomScale
        let maxX = max(-inset.left, contentSize.width - bounds.width + inset.right)
        let maxY = max(-inset.top, contentSize.height - bounds.height + inset.bottom)
        contentOffset = CGPoint(x: min(max(x, -inset.left), maxX), y: min(max(y, -inset.top), maxY))
    }

    var documentSize: CGSize {
        get { documentView?.bounds.size ?? .zero }
        set {
            documentView?.bounds = CGRect(origin: .zero, size: newValue)
            _center()
        }
    }

    func reveal(_ rect: CGRect) {
        guard let documentView else { return }
        scrollRectToVisible(convert(rect, from: documentView), animated: false)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != size else { return }
        size = bounds.size
        _center()
        onViewportChange?()
    }

    override func adjustedContentInsetDidChange() {
        super.adjustedContentInsetDidChange()
        _center()
        onViewportChange?()
    }

    private var _origin: CGPoint {
        documentView?.frame.origin ?? .zero
    }

    private func _center() {
        guard let documentView else { return }
        let scale = zoomScale
        let content = CGSize(width: documentView.bounds.width * scale, height: documentView.bounds.height * scale)
        let pixel = backingScale
        let inset = adjustedContentInset
        let room = CGSize(width: bounds.width - inset.left - inset.right, height: bounds.height - inset.top - inset.bottom)
        let dx = content.width < room.width ? ((room.width - content.width) / 2 * pixel).rounded() / pixel : 0
        let dy = content.height < room.height ? ((room.height - content.height) / 2 * pixel).rounded() / pixel : 0
        if contentSize != content { contentSize = content }
        let center = CGPoint(x: dx + content.width / 2, y: dy + content.height / 2)
        if documentView.center != center { documentView.center = center }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        documentView
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        onViewportChange?()
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        _center()
        onViewportChange?()
    }

    func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
        isLiveMagnifying = true
        onMagnifyStart?()
    }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        guard isLiveMagnifying else { return }
        isLiveMagnifying = false
        onMagnifyEnd?()
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        let v = panGestureRecognizer.velocity(in: self)
        if onSwipe?(abs(v.x) > abs(v.y) ? CGVector(dx: v.x, dy: 0) : CGVector(dx: 0, dy: v.y)) == true {
            panGestureRecognizer.isEnabled = false
            panGestureRecognizer.isEnabled = true
            return
        }
        onDragStart?()
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { onMoveEnd?() }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        onMoveEnd?()
    }

    func scrollViewDidScrollToTop(_ scrollView: UIScrollView) {
        onMoveEnd?()
    }
}
#endif
