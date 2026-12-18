#if os(iOS)
import UIKit

final class DocumentScrollView: UIScrollView, UIScrollViewDelegate {
    let lineScroll: CGFloat = 10
    let settleDelay: CFTimeInterval = 0
    private(set) var isLiveMagnifying = false
    private(set) var isAnimatingZoom = false
    private var zooms = 0
    private var keyboard: CGFloat = 0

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
        contentInsetAdjustmentBehavior = .always
    }

    required init?(coder: NSCoder) {
        nil
    }

    var _area: CGSize {
        bounds.size
    }

    var _insets: UIEdgeInsets {
        let all = adjustedContentInset, own = contentInset
        return UIEdgeInsets(
            top: all.top - own.top,
            left: all.left - own.left,
            bottom: all.bottom - own.bottom,
            right: all.right - own.right
        )
    }

    func avoid(_ frame: CGRect) {
        guard let screen = window?.screen else { return }
        keyboard = max(0, bounds.intersection(convert(frame, from: screen.coordinateSpace)).height - _insets.bottom)
        verticalScrollIndicatorInsets.bottom = keyboard
        _center()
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
        CGRect(
            x: contentOffset.x / zoomScale,
            y: contentOffset.y / zoomScale,
            width: bounds.width / zoomScale,
            height: bounds.height / zoomScale
        )
    }

    func scrollClip(to origin: CGPoint) {
        contentOffset = _clamped(CGPoint(x: origin.x * zoomScale, y: origin.y * zoomScale))
    }

    override func scrollRectToVisible(_ rect: CGRect, animated: Bool) {
        let shown = bounds.inset(by: adjustedContentInset)
        let target = CGPoint(
            x: contentOffset.x + Self._shift(rect.minX, rect.maxX, into: shown.minX, shown.maxX),
            y: contentOffset.y + Self._shift(rect.minY, rect.maxY, into: shown.minY, shown.maxY)
        )
        setContentOffset(_clamped(target), animated: animated)
    }

    private static func _shift(_ low: CGFloat, _ high: CGFloat, into start: CGFloat, _ end: CGFloat) -> CGFloat {
        if low < start { return low - start }
        if high > end { return min(high - end, low - start) }
        return 0
    }

    private func _clamped(_ offset: CGPoint) -> CGPoint {
        let inset = adjustedContentInset
        let maxX = max(-inset.left, contentSize.width - bounds.width + inset.right)
        let maxY = max(-inset.top, contentSize.height - bounds.height + inset.bottom)
        return CGPoint(x: min(max(offset.x, -inset.left), maxX), y: min(max(offset.y, -inset.top), maxY))
    }

    func adjust(_ body: () -> Void) {
        body()
    }

    func animate(_ animation: ZoomAnimation, done: @escaping () -> Void) {
        let end = animation.step(1)
        let apply = { [self] in
            magnification = end.magnification
            scrollClip(to: end.origin)
        }
        zooms += 1
        guard animation.duration > 0 else {
            isAnimatingZoom = false
            apply()
            return done()
        }
        let current = zooms
        isAnimatingZoom = true
        UIView.animate(withDuration: animation.duration, animations: apply) { [weak self] _ in
            guard let self, current == zooms else { return }
            isAnimatingZoom = false
            done()
        }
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
        _center()
        host?.viewportChanged()
    }

    override func adjustedContentInsetDidChange() {
        super.adjustedContentInsetDidChange()
        setNeedsLayout()
    }

    private func _center() {
        guard let documentView else { return }
        let scale = zoomScale
        let content = CGSize(width: documentView.bounds.width * scale, height: documentView.bounds.height * scale)
        let pixel = backingScale
        let system = _insets
        let room = CGSize(width: bounds.width - system.left - system.right, height: bounds.height - system.top - system.bottom)
        let dx = content.width < room.width ? ((room.width - content.width) / 2 * pixel).rounded() / pixel : 0
        let dy = content.height < room.height ? ((room.height - content.height) / 2 * pixel).rounded() / pixel : 0
        if contentSize != content { contentSize = content }
        let center = CGPoint(x: content.width / 2, y: content.height / 2)
        if documentView.center != center { documentView.center = center }
        let inset = UIEdgeInsets(top: dy, left: dx, bottom: dy + keyboard, right: dx)
        if contentInset != inset { contentInset = inset }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        documentView
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        setNeedsLayout()
    }

    func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
        isLiveMagnifying = true
        host?.magnifyStarted()
    }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        guard isLiveMagnifying else { return }
        isLiveMagnifying = false
        host?.magnifyEnded()
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        let v = panGestureRecognizer.velocity(in: self)
        if host?.turnPage(by: abs(v.x) > abs(v.y) ? CGVector(dx: v.x, dy: 0) : CGVector(dx: 0, dy: v.y)) == true {
            panGestureRecognizer.isEnabled = false
            panGestureRecognizer.isEnabled = true
            return
        }
        host?.dragStarted()
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { host?.viewportChanged() }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        host?.viewportChanged()
    }

    func scrollViewDidScrollToTop(_ scrollView: UIScrollView) {
        host?.viewportChanged()
    }
}
#endif
