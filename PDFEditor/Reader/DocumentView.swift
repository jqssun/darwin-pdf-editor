import AppKit
import SwiftUI

final class DeliveryToken: @unchecked Sendable {
    weak var view: DocumentView?

    func deliver(_ key: RenderKey) {
        DispatchQueue.main.async { [self] in
            MainActor.assumeIsolated {
                view?.apply(key)
            }
        }
    }
}

final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposedBounds)
        guard let size = documentView?.frame.size else { return rect }
        let scale = window?.backingScaleFactor ?? 2
        if rect.width > size.width {
            rect.origin.x = ((size.width - rect.width) / 2 * scale).rounded() / scale
        }
        if rect.height > size.height {
            rect.origin.y = ((size.height - rect.height) / 2 * scale).rounded() / scale
        }
        return rect
    }
}

final class DocumentScrollView: NSScrollView {
    var onViewportChange: (() -> Void)?
    var onMagnifyEnd: (() -> Void)?
    var onSmartMagnify: ((CGPoint) -> Void)?
    private(set) var isLiveMagnifying = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        contentView = CenteringClipView()
        allowsMagnification = true
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(_beginLiveMagnify), name: NSScrollView.willStartLiveMagnifyNotification, object: self)
        center.addObserver(self, selector: #selector(_endLiveMagnify), name: NSScrollView.didEndLiveMagnifyNotification, object: self)
    }

    required init?(coder: NSCoder) {
        nil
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
    }

    @objc private func _endLiveMagnify() {
        isLiveMagnifying = false
        onMagnifyEnd?()
    }
}

final class DocumentView: NSView {
    private var model: ReaderModel?
    private let token = DeliveryToken()
    private var frames: [PageFrame] = []
    private var zoom: CGFloat = 1
    private var generation: Int?
    private var pages: [Int: PageView] = [:]
    private var spare: [PageView] = []
    private var pendingDetails: [Int: RenderRequest] = [:]
    private var anchor: CGPoint?
    private var isRelayouting = false
    private var reportScheduled = false

    override var isFlipped: Bool {
        true
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        token.view = self
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        viewportChanged()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        viewportChanged()
    }

    func sync(to model: ReaderModel) {
        self.model = model
        guard let scroll = enclosingScrollView else { return }
        var changed = false
        if generation != model.documentGeneration {
            generation = model.documentGeneration
            pages.values.forEach(_recycle)
            pages = [:]
            pendingDetails = [:]
            frames = []
            changed = true
        }
        if frames.count != model.frames.count || zoom != model.zoom || scroll.magnification != 1 {
            _relayout(model, scroll)
            changed = true
        }
        if let page = model.consumeReveal() {
            _scrollTo(page: page, in: scroll)
            changed = true
        }
        if changed {
            viewportChanged()
        }
    }

    func magnifyEnded() {
        guard let model, let scroll = enclosingScrollView else { return }
        let clip = scroll.contentView.bounds
        anchor = CGPoint(x: clip.midX, y: clip.midY)
        model.setZoom(zoom * scroll.magnification)
        sync(to: model)
    }

    func smartMagnify(at point: CGPoint) {
        guard let model, let fit = model.fitWidthZoom else { return }
        anchor = point
        model.setZoom(abs(zoom - fit) < 0.01 ? fit * 2 : fit)
        sync(to: model)
    }

    func viewportChanged() {
        guard !isRelayouting, let model, generation == model.documentGeneration, let scheduler = model.scheduler,
              let scroll = enclosingScrollView as? DocumentScrollView, let window else { return }
        model.viewportWidth = scroll.contentSize.width
        _scheduleReport()
        let visible = visibleRect
        guard !visible.isEmpty else { return }
        let ahead = PageLayout.intersectingFrames(frames, region: visible.insetBy(dx: 0, dy: -visible.height))
        _updatePages(ahead, cache: model.cache)

        var thumbnails: [RenderJob] = []
        var details: [RenderJob] = []
        var prefetch: [RenderJob] = []
        let bitmap = CGSize(width: window.frame.width * 5 / 3, height: window.frame.height * 5 / 3)
        for frame in ahead {
            guard let page = pages[frame.index] else { continue }
            let onScreen = frame.rect.intersects(visible)
            if page.thumbnail == nil {
                let size = CGSize(width: frame.rect.width / zoom, height: frame.rect.height / zoom)
                let job = RenderJob(request: .thumbnail(page: frame.index, size: size), isVisible: onScreen)
                if onScreen { thumbnails.append(job) } else { prefetch.append(job) }
            }
            guard !scroll.isLiveMagnifying else { continue }
            let target = onScreen ? visible : Self._approach(frame.rect, from: visible)
            if let request = _detail(for: frame, visible: target, bitmap: bitmap, scale: window.backingScaleFactor, cache: model.cache) {
                let job = RenderJob(request: request, isVisible: onScreen)
                if onScreen { details.append(job) } else { prefetch.append(job) }
            }
        }
        let token = token
        scheduler.note(thumbnails + details + prefetch) { token.deliver($0) }
    }

    func apply(_ key: RenderKey) {
        guard let model, let page = pages[key.page], let image = model.cache.image(for: key) else { return }
        switch key {
        case .thumbnail:
            page.thumbnail = image
        case let .detail(index, zoomMillis, scaleTag, pixels):
            guard let scale = window?.backingScaleFactor, zoomMillis == _zoomMillis, scaleTag == Self._scaleTag(scale) else { return }
            let rect = CGRect(
                x: CGFloat(pixels.x) / scale,
                y: CGFloat(pixels.y) / scale,
                width: CGFloat(pixels.width) / scale,
                height: CGFloat(pixels.height) / scale
            )
            page.setDetail(image, key: key, rect: rect)
            if pendingDetails[index]?.key == key {
                pendingDetails[index] = nil
            }
        }
    }

    private func _relayout(_ model: ReaderModel, _ scroll: NSScrollView) {
        let clip = scroll.contentView
        let point = anchor ?? CGPoint(x: clip.bounds.midX, y: clip.bounds.midY)
        anchor = nil
        let onScreen = CGPoint(
            x: (point.x - clip.bounds.minX) * scroll.magnification,
            y: (point.y - clip.bounds.minY) * scroll.magnification
        )
        let pinned = _pagePoint(point)

        isRelayouting = true
        defer { isRelayouting = false }
        frames = model.frames
        zoom = model.zoom
        if scroll.magnification != 1 {
            scroll.magnification = 1
        }
        scroll.minMagnification = PageLayout.minZoom / zoom
        scroll.maxMagnification = PageLayout.maxZoom / zoom
        setFrameSize(model.contentSize)
        if let pinned, frames.indices.contains(pinned.index) {
            let rect = frames[pinned.index].rect
            var bounds = clip.bounds
            bounds.origin = CGPoint(x: rect.minX + pinned.local.x * zoom - onScreen.x, y: rect.minY + pinned.local.y * zoom - onScreen.y)
            clip.scroll(to: clip.constrainBoundsRect(bounds).origin)
            scroll.reflectScrolledClipView(clip)
        }
        for (index, page) in pages where frames.indices.contains(index) {
            page.place(frames[index].rect, zoom: zoom)
        }
        let current = _zoomMillis
        model.cache.removeAll { key in
            guard case let .detail(_, zoomMillis, _, _) = key else { return false }
            return zoomMillis != current
        }
        pendingDetails = [:]
    }

    private func _pagePoint(_ point: CGPoint) -> (index: Int, local: CGPoint)? {
        guard !frames.isEmpty else { return nil }
        let index = PageLayout.frameIndex(containingY: point.y, frames: frames) ?? frames.count - 1
        let rect = frames[index].rect
        return (index, CGPoint(x: (point.x - rect.minX) / zoom, y: (point.y - rect.minY) / zoom))
    }

    private func _updatePages(_ ahead: [PageFrame], cache: RenderCache) {
        let keep = Set(ahead.map(\.index))
        for (index, page) in pages where !keep.contains(index) {
            pages[index] = nil
            pendingDetails[index] = nil
            _recycle(page)
        }
        for frame in ahead {
            if let page = pages[frame.index] {
                if page.thumbnail == nil {
                    page.thumbnail = cache.image(for: .thumbnail(page: frame.index))
                }
                continue
            }
            let page = spare.popLast() ?? PageView()
            page.place(frame.rect, zoom: zoom)
            page.thumbnail = cache.image(for: .thumbnail(page: frame.index))
            addSubview(page)
            pages[frame.index] = page
        }
    }

    private func _recycle(_ page: PageView) {
        page.removeFromSuperview()
        page.reset()
        spare.append(page)
    }

    private func _detail(for frame: PageFrame, visible: CGRect, bitmap: CGSize, scale: CGFloat, cache: RenderCache) -> RenderRequest? {
        guard let page = pages[frame.index] else { return nil }
        let seen = frame.rect.intersection(visible).offsetBy(dx: -frame.rect.minX, dy: -frame.rect.minY)
        let scaleTag = Self._scaleTag(scale)
        if page.detailCovers(seen, zoomMillis: _zoomMillis, scaleTag: scaleTag) {
            pendingDetails[frame.index] = nil
            return nil
        }
        if let pending = pendingDetails[frame.index],
           case let .detail(_, zoomMillis, pendingScale, _) = pending.key,
           zoomMillis == _zoomMillis, pendingScale == scaleTag, pending.rect.contains(seen)
        {
            return pending
        }
        guard let request = RenderRequest.detail(page: frame, visible: visible, bitmap: bitmap, zoom: zoom, scale: scale)
        else { return nil }
        if let image = cache.image(for: request.key) {
            page.setDetail(image, key: request.key, rect: request.rect)
            pendingDetails[frame.index] = nil
            return nil
        }
        pendingDetails[frame.index] = request
        return request
    }

    private static func _approach(_ page: CGRect, from visible: CGRect) -> CGRect {
        let dy = page.minY >= visible.maxY ? page.minY - visible.minY : page.maxY - visible.maxY
        return visible.offsetBy(dx: 0, dy: dy)
    }

    private var _zoomMillis: Int {
        Int((zoom * 1000).rounded())
    }

    private static func _scaleTag(_ scale: CGFloat) -> Int {
        Int((scale * 100).rounded())
    }

    private func _scheduleReport() {
        guard !reportScheduled else { return }
        reportScheduled = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                self?._report()
            }
        }
    }

    private func _report() {
        reportScheduled = false
        guard let model, !frames.isEmpty else { return }
        let probe = visibleRect.minY + PageLayout.margin
        model.noteVisiblePage(PageLayout.frameIndex(containingY: probe, frames: frames) ?? frames.count - 1)
    }

    private func _scrollTo(page: Int, in scroll: NSScrollView) {
        guard frames.indices.contains(page) else { return }
        let clip = scroll.contentView
        var bounds = clip.bounds
        bounds.origin.y = frames[page].rect.minY - PageLayout.margin
        clip.scroll(to: clip.constrainBoundsRect(bounds).origin)
        scroll.reflectScrolledClipView(clip)
    }
}

struct DocumentScrollRepresentable: NSViewRepresentable {
    @ObservedObject var model: ReaderModel

    func makeNSView(context: Context) -> DocumentScrollView {
        let scroll = DocumentScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.backgroundColor = .windowBackgroundColor
        let document = DocumentView(frame: .zero)
        scroll.documentView = document
        scroll.onViewportChange = { [weak document] in
            document?.viewportChanged()
        }
        scroll.onMagnifyEnd = { [weak document] in
            document?.magnifyEnded()
        }
        scroll.onSmartMagnify = { [weak document] point in
            document?.smartMagnify(at: point)
        }
        return scroll
    }

    func updateNSView(_ scroll: DocumentScrollView, context: Context) {
        (scroll.documentView as? DocumentView)?.sync(to: model)
    }
}
