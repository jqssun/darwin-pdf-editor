import Combine
import QuartzCore
#if os(macOS)
import AppKit
#else
import UIKit
#endif

final class DocumentView: PlatformView {
    private static let zoomDuration: CFTimeInterval = 0.25
    private static let arrowLines: CGFloat = 5

    private(set) var model: ReaderModel?
    private let token = DeliveryToken()
    private(set) var frames: [PageFrame] = []
    private(set) var zoom: CGFloat = 1
    private var scale: CGFloat = 0
    private var generation: Int?
    private(set) var pages: [Int: PageView] = [:]
    private var spare: [PageView] = []
    private var pendingDetails: [Int: RenderRequest] = [:]
    private var throttle = ScrollThrottle()
    private var settleTimer: Timer?
    private var detailBudget = 0
    private var anchor: CGPoint?
    private var isRelayouting = false
    private var reportScheduled = false
    private var editorChanges: Set<AnyCancellable> = []
    var windowChanges: Set<AnyCancellable> = []
    var autoscrollTimer: Timer?
    var input = InputState()
    private(set) var hosted: [(view: PlatformView, page: Int, rect: CGRect)] = []
    private var bubbles: [PlatformView] = []
    private var flashes = 0
    private(set) lazy var magnifier = Magnifier(self)

    private var _viewport: CGRect {
        scroller?.viewport ?? shown
    }

    var seen: CGRect {
        _viewport.intersection(bounds)
    }

    override var undoManager: UndoManager? {
        guard let editor = model?.editor else { return nil }
        return editor.tool.undo ?? editor.undoManager
    }

    override init(frame frameRect: CGRect) {
        super.init(frame: frameRect)
        token.target = { [weak self] in self?.apply($0, duration: $1) }
        setUp()
    }

    required init?(coder: NSCoder) {
        nil
    }

    func windowChanged() {
        magnifier.show(window != nil && model?.magnifies == true)
        viewportChanged()
    }

    func observe(_ window: AnyObject?, key: [Notification.Name]) {
        windowChanges = []
        guard let window else { return }
        let center = NotificationCenter.default
        Publishers.MergeMany(key.map { center.publisher(for: $0) })
            .filter { [weak window] in $0.object as AnyObject? === window }
            .sink { [weak self] _ in self?._redrawMarks() }
            .store(in: &windowChanges)
        center.publisher(for: Theme.changed)
            .sink { [weak self] _ in self?._retheme() }
            .store(in: &windowChanges)
    }

    func claimFocus() {
        if !hasFocus(in: self) { takeFocus() }
    }

    @discardableResult
    func beginTool(_ event: PointerEvent) -> Bool {
        guard let editor = model?.editor, let hit = hit(event) else { return false }
        editor.tool.begin(hit, editor: editor)
        return true
    }

    @discardableResult
    func dragTool(_ event: PointerEvent, with tool: PageTool? = nil) -> Bool {
        dragTool([event], with: tool)
    }

    @discardableResult
    func dragTool(_ events: [PointerEvent], with tool: PageTool? = nil) -> Bool {
        let hits = events.compactMap(hit)
        guard let editor = model?.editor, !hits.isEmpty else { return false }
        (tool ?? editor.tool).drag(hits, editor: editor)
        return true
    }

    @discardableResult
    func endTool(_ event: PointerEvent, with tool: PageTool? = nil) -> Bool {
        guard let editor = model?.editor, let hit = hit(event) else { return false }
        (tool ?? editor.tool).end(hit, editor: editor)
        return true
    }

    func menu(at event: PointerEvent) -> [MenuNode] {
        claimFocus()
        guard let editor = model?.editor, let hit = hit(event) else { return [] }
        return editor.tool.menu(for: hit, editor: editor)
    }

    func handle(_ key: KeyCommand) -> Bool {
        let editor = model?.editor
        return editor.map { $0.tool.command(key, editor: $0) } == true || navigate(key)
    }

    func startAutoscroll() {
        autoscrollTimer?.invalidate()
        let timer = Timer(fire: Date(timeIntervalSinceNow: 0.1), interval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.autoscrollTick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        autoscrollTimer = timer
    }

    func stopAutoscroll() {
        autoscrollTimer?.invalidate()
        autoscrollTimer = nil
    }

    func hit(_ event: PointerEvent) -> PageHit? {
        guard let spot = locate(event.location), let page = model?.editor?.doc.page(at: spot.index) else { return nil }
        return PageHit(page: page, index: spot.index, point: spot.point, zoom: zoom, event: event)
    }

    var restingCursor: Cursor {
        magnifier.isShown ? .invisible : editor?.tool.cursor ?? .arrow
    }

    func hover(_ event: PointerEvent, covered: Bool) -> Cursor? {
        guard !magnifier.isShown else { return .invisible }
        guard let editor = model?.editor else { return nil }
        return editor.tool.hover(covered ? nil : hit(event), editor: editor) ?? (covered ? nil : editor.tool.cursor)
    }

    func textSelectionChanged(on indices: Set<Int>) {
        indices.forEach { _showSelection(on: $0) }
        input.textChanged()
        magnifier.refresh()
    }

    func redraw(page index: Int) {
        guard let view = pages[index], let tool = model?.editor?.tool else { return }
        view.overlay.redrawAnnotations()
        _accessorize(view, tool: tool)
        magnifier.refresh()
    }

    func preview(page index: Int, rect: CGRect?) {
        guard let view = pages[index], let tool = model?.editor?.tool else { return }
        view.overlay.redrawTool(rect)
        _accessorize(view, tool: tool)
    }

    private func _redrawMarks() {
        pages.values.forEach { $0.overlay.marks.needsDisplay = true }
    }

    func isHosted(_ view: PlatformView) -> Bool {
        hosted.contains { view.isDescendant(of: $0.view) } || pages.values.contains { $0.accessory.map(view.isDescendant) == true }
    }

    func sync(to model: ReaderModel, force: Bool = false) {
        self.model = model
        guard let scroll = scroller, !scroll.isAnimatingZoom, !scroll.isLiveMagnifying else { return }
        var changed = false
        if generation != model.documentGeneration {
            generation = model.documentGeneration
            editorChanges = []
            if let editor = model.editor {
                editor.host = self
                editor.pageChanged
                    .sink { [weak self] index in
                        guard let self, let page = pages[index], let tool = self.model?.editor?.tool else { return }
                        page.overlay.redrawCommitted()
                        _accessorize(page, tool: tool)
                        magnifier.refresh()
                    }
                    .store(in: &editorChanges)
                editor.search.objectWillChange
                    .sink { [weak self] in self?._redrawMarks() }
                    .store(in: &editorChanges)
                editor.objectWillChange
                    .sink { [weak self] in self?._mark() }
                    .store(in: &editorChanges)
                editor.$tool
                    .sink { [weak self] tool in
                        guard let self else { return }
                        input.toolChanged(tool)
                        cursorChanged()
                        for (index, page) in pages {
                            page.overlay.redraw()
                            page.accessory = nil
                            _accessorize(page, tool: tool)
                            _showSelection(on: index, tool: tool)
                        }
                    }
                    .store(in: &editorChanges)
            }
            pages.values.forEach(_recycle)
            pages = [:]
            pendingDetails = [:]
            throttle = ScrollThrottle()
            frames = []
            detailBudget = 0
            changed = true
        }
        if zoom != model.zoom {
            model.scheduler?.cancelAll()
        }
        if frames != model.frames || zoom != model.zoom || force {
            _relayout(model, scroll)
            changed = true
        }
        let reveal = model.consumeReveal()
        if let reveal {
            _scrollTo(reveal, in: scroll)
            changed = true
        }
        if changed {
            viewportChanged()
        }
        if let reveal, reveal.flash {
            _flash(reveal.rects, page: reveal.page)
        }
        magnifier.show(model.magnifies)
        if let request = model.consumeZoom() {
            _zoom(to: request, in: scroll)
        }
    }

    func dragStarted() {
        throttle.beginDrag(pages: Array(pages.keys), at: CFAbsoluteTimeGetCurrent())
    }

    func viewportChanged() {
        guard !isRelayouting, let model, let scroll = scroller, let window else { return }
        model.viewportSize = scroll.viewportSize
        magnifier.refresh()
        guard generation == model.documentGeneration, let scheduler = model.scheduler else { return }
        _scheduleReport()
        _adopt(scale: backingScale, cache: model.cache)
        let visible = shown
        guard !visible.isEmpty else { return }
        let bitmap = CGSize(width: window.frame.width * 5 / 3, height: window.frame.height * 5 / 3)
        let budget = Int(bitmap.width * bitmap.height * scale * scale) * 6
        if budget != detailBudget {
            detailBudget = budget
            model.cache.details.limit(to: budget)
        }
        let reach = min(visible.height / 3, max(0, (bitmap.height - visible.height) / 2))
        let extended = visible.insetBy(dx: 0, dy: -reach)
        let shown = PageLayout.intersectingFrames(frames, region: extended)
        _updatePages(shown, cache: model.cache, recycles: !scroll.isAnimatingZoom)
        if !scroll.isLiveMagnifying, !scroll.isAnimatingZoom { _expose(shown, visible: visible, extended: extended) }
        let screen = _screenJobs(
            shown,
            needed: visible.insetBy(dx: 0, dy: -reach / 2),
            extended: extended,
            bitmap: bitmap,
            scroll: scroll,
            cache: model.cache
        )
        let current = _visiblePage(model) ?? model.currentPage
        let thumbnails = _thumbnailJobs(shown, current: current, sizes: model.pageSizes, cache: model.cache)
        let token = token
        scheduler.note(screen + thumbnails) { token.deliver($0, duration: $1) }
    }

    private func _relayout(_ model: ReaderModel, _ scroll: DocumentScrollView) {
        _dropBubbles()
        let clip = scroll.clip
        let point = anchor ?? (model.fit == .none ? CGPoint(x: _viewport.midX, y: _viewport.midY) : _readingPoint)
        anchor = nil
        let onScreen = CGPoint(
            x: (point.x - clip.minX) * scroll.magnification,
            y: (point.y - clip.minY) * scroll.magnification
        )
        let pinned = _pagePoint(point)

        isRelayouting = true
        defer { isRelayouting = false }
        frames = model.frames
        zoom = model.zoom
        scroll.adjust {
            if scroll.magnification != 1 {
                scroll.magnification = 1
            }
            scroll.minMagnification = PageLayout.minZoom / zoom
            scroll.maxMagnification = PageLayout.maxZoom / zoom
            scroll.documentSize = model.contentSize
            if let pinned, let rect = frames[page: pinned.index]?.rect {
                let pixel = max(scale, 1)
                scroll.scrollClip(to: CGPoint(
                    x: ((rect.minX + pinned.local.x * zoom - onScreen.x) * pixel).rounded() / pixel,
                    y: ((rect.minY + pinned.local.y * zoom - onScreen.y) * pixel).rounded() / pixel
                ))
            }
        }
        for (index, page) in pages {
            if let frame = frames[page: index] { page.place(frame.rect, zoom: zoom) }
        }
        for item in hosted {
            _place(item.view, page: item.page, rect: item.rect)
        }
        let current = _zoomMillis
        model.cache.details.removeAll { key in
            guard case let .detail(_, zoomMillis, _, _) = key else { return false }
            return zoomMillis != current
        }
        pendingDetails = [:]
    }

    private func _pagePoint(_ point: CGPoint) -> (index: Int, local: CGPoint)? {
        guard let index = _index(at: point) else { return nil }
        let rect = frames[index].rect
        return (frames[index].index, CGPoint(x: (point.x - rect.minX) / zoom, y: (point.y - rect.minY) / zoom))
    }

    func locate(_ point: CGPoint, on index: Int? = nil) -> (index: Int, point: CGPoint)? {
        let frame = if let index { frames[page: index] } else { _index(at: point).map { frames[$0] } }
        guard let frame, let page = model?.editor?.doc.page(at: frame.index) else { return nil }
        let local = CGPoint(x: point.x - frame.rect.minX, y: point.y - frame.rect.minY)
        return (frame.index, PageGeometry(page: page, zoom: zoom).pagePoint(local))
    }

    private func _updatePages(_ shown: [PageFrame], cache: RenderStore, recycles: Bool) {
        let keep = Set(shown.map(\.index))
        for (index, page) in pages where recycles && !keep.contains(index) {
            pages[index] = nil
            pendingDetails[index] = nil
            throttle.forget(page: index)
            _recycle(page)
        }
        for frame in shown {
            if let page = pages[frame.index] {
                if page.thumbnail == nil {
                    page.thumbnail = cache.image(for: .thumbnail(page: frame.index))
                }
                continue
            }
            let page = spare.popLast() ?? PageView()
            page.theme = Theme.current
            page.place(frame.rect, zoom: zoom)
            page.thumbnail = cache.image(for: .thumbnail(page: frame.index))
            page.overlay.page = model?.editor?.doc.page(at: frame.index)
            page.overlay.editor = model?.editor
            if let tool = model?.editor?.tool { _accessorize(page, tool: tool) }
            insertPage(page)
            pages[frame.index] = page
            _showSelection(on: frame.index)
        }
        _mark()
    }

    private func _mark() {
        let marks = model?.editor?.doc.bookmarks ?? []
        pages.forEach { $1.marked = marks.contains($0) }
    }

    private func _expose(_ shown: [PageFrame], visible: CGRect, extended: CGRect) {
        for frame in shown {
            guard let page = pages[frame.index] else { continue }
            let origin = frame.rect.origin
            if !page.exposes(visible.offsetBy(dx: -origin.x, dy: -origin.y)) {
                page.expose(extended.offsetBy(dx: -origin.x, dy: -origin.y))
            }
        }
    }

    private func _accessorize(_ view: PageView, tool: PageTool) {
        guard let page = view.overlay.page else { return }
        view.accessory = tool.accessory(for: page, current: view.accessory)
    }

    private func _place(_ view: PlatformView, page: Int, rect: CGRect) {
        let frame = viewRect(rect, page: page)
        view.isHidden = frame == nil
        if let frame { view.frame = frame }
    }

    func viewRect(_ rect: CGRect, page: Int) -> CGRect? {
        guard let origin = frames[page: page]?.rect.origin, let pdf = model?.editor?.doc.page(at: page) else { return nil }
        return PageGeometry(page: pdf, zoom: zoom).viewRect(rect).offsetBy(dx: origin.x, dy: origin.y)
    }

    private func _recycle(_ page: PageView) {
        page.removeFromSuperview()
        page.reset()
        spare.append(page)
    }

    private func _index(at point: CGPoint) -> Int? {
        PageLayout.frameIndex(at: point, frames: frames)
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
        guard let model, let page = _visiblePage(model) else { return }
        model.noteVisiblePage(page)
    }

    private var _readingPoint: CGPoint {
        CGPoint(x: seen.minX + PageLayout.margin, y: seen.minY + PageLayout.margin)
    }

    private func _visiblePage(_ model: ReaderModel) -> Int? {
        let visible = seen
        let shown = PageLayout.intersectingFrames(frames, region: visible)
        guard frames == model.frames,
              let page = shown.max(by: { Self._area($0, in: visible) < Self._area($1, in: visible) }) else { return nil }
        let current = frames[page: model.currentPage]
        let keep = current.map { $0.row == page.row && $0.rect.intersects(visible) } == true
        return keep ? model.currentPage : page.index
    }

    private static func _area(_ frame: PageFrame, in rect: CGRect) -> CGFloat {
        let seen = frame.rect.intersection(rect)
        return seen.isNull ? 0 : seen.width * seen.height
    }

    private func _scrollTo(_ reveal: Reveal, in scroll: DocumentScrollView) {
        if let point = reveal.point, let spot = viewRect(CGRect(origin: point, size: .zero), page: reveal.page) {
            _show(spot.origin, in: scroll)
        } else if let bounds = reveal.bounds, let target = viewRect(bounds, page: reveal.page) {
            scroll.reveal(target.insetBy(dx: -PageLayout.margin, dy: -PageLayout.margin))
        } else if let frame = frames[page: reveal.page] {
            _show(frame.origin(end: reveal.end, in: _viewport.size), in: scroll)
        }
    }

    private func _show(_ origin: CGPoint, in scroll: DocumentScrollView) {
        let seen = _viewport
        let clip = scroll.clip.origin
        scroll.scrollClip(to: CGPoint(x: origin.x - seen.minX + clip.x, y: origin.y - seen.minY + clip.y))
    }

    private func _flash(_ rects: [CGRect], page index: Int) {
        _dropBubbles()
        flashes += 1
        let token = flashes
        guard let file = model?.file, let frame = frames[page: index]?.rect else { return }
        let scale = backingScale
        let targets = rects.compactMap { viewRect($0, page: index)?.insetBy(dx: -3, dy: -2).intersection(frame) }.filter { !$0.isEmpty }
        let requests = targets.map { target in
            let local = target.offsetBy(dx: -frame.minX, dy: -frame.minY)
            let pixels = PixelRect(
                x: Int((local.minX * scale).rounded(.down)),
                y: Int((local.minY * scale).rounded(.down)),
                width: Int((local.width * scale).rounded(.up)),
                height: Int((local.height * scale).rounded(.up))
            )
            return RenderRequest(
                key: .detail(page: index, zoomMillis: _zoomMillis, scaleTag: Self._scaleTag(scale), pixels: pixels),
                rect: local,
                pageSize: frame.size,
                pixelsPerPoint: scale
            )
        }
        Task { [weak self] in
            let contents = await Task.detached { requests.map { file.render($0) { false } } }.value
            guard let self, token == flashes, let overlay = pages[index]?.overlay, let page = overlay.page else { return }
            for (target, (request, content)) in zip(targets, zip(requests, contents)) {
                guard let content, let image = FindBubble.image(content, overlay: overlay, page: page, rect: request.rect, scale: scale)
                else { continue }
                let bubble = FindBubble(image: image, frame: target)
                addSubview(bubble)
                bubbles.append(bubble)
                bubble.show()
            }
        }
    }

    private func _dropBubbles() {
        bubbles.forEach { $0.removeFromSuperview() }
        bubbles = []
    }

    private func _retheme() {
        scroller?.backgroundColor = Theme.current.gap
        pages.values.forEach { $0.theme = Theme.current }
        magnifier.refresh()
    }

    func overlay(on page: Int) -> AnnotationOverlay? {
        pages[page]?.overlay
    }
}

extension DocumentView {
    func magnifyStarted() {
        model?.cancelFit()
        _zoomStarted()
    }

    func magnifyEnded() {
        guard let model, let scroll = scroller else { return }
        let seen = _viewport
        let target = zoom * scroll.magnification
        if let fit = model.snapZoom(for: target), abs(fit - target) > 0.0005 {
            _animateZoom(to: fit, anchor: _anchorPageCenter(in: seen), refits: true)
        } else {
            _bake(anchor: CGPoint(x: seen.midX, y: seen.midY), refits: true)
        }
    }

    #if os(macOS)
    func smartMagnify(at point: CGPoint) {
        guard let model, let initial = model.fitWidthZoom, let scroll = scroller else { return }
        model.cancelFit()
        let current = zoom * scroll.magnification
        _animateZoom(to: abs(current - initial) < 0.01 ? initial * 2 : initial, anchor: point)
    }
    #endif

    private func _zoom(to request: ZoomRequest, in scroll: DocumentScrollView) {
        let clip = scroll.clip
        let seen = _viewport
        let center = CGPoint(x: seen.midX, y: seen.midY)
        switch request {
        case let .scale(target):
            _animateZoom(to: target, anchor: center)
        case let .area(page, rect):
            guard let area = viewRect(rect, page: page), area.width > 0, area.height > 0 else { return }
            let room = seen.insetBy(dx: 10, dy: 10)
            _animateZoom(
                to: zoom * min(room.width / area.width, room.height / area.height),
                anchor: CGPoint(x: area.midX, y: area.midY),
                toward: CGPoint(x: (center.x - clip.minX) * scroll.magnification, y: (center.y - clip.minY) * scroll.magnification),
                duration: 0.2,
                refits: true
            )
        }
    }

    private func _bake(anchor point: CGPoint, refits: Bool = false) {
        guard let model, let scroll = scroller else { return }
        anchor = point
        _hold(scroll.settleDelay)
        model.setZoom(zoom * scroll.magnification, refit: refits)
        sync(to: model, force: true)
        guard !scroll.isLiveMagnifying else { return }
        for item in hosted where item.view is PinchHidden && item.view.isHidden {
            _place(item.view, page: item.page, rect: item.rect)
        }
    }

    private func _hold(_ delay: CFTimeInterval) {
        settleTimer?.invalidate()
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.settleTimer = nil
                self?.viewportChanged()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        settleTimer = timer
    }

    private func _animateZoom(
        to target: CGFloat,
        anchor point: CGPoint,
        toward screen: CGPoint? = nil,
        duration: CFTimeInterval = zoomDuration,
        refits: Bool = false
    ) {
        guard let scroll = scroller else { return }
        let from = scroll.magnification
        let clip = scroll.clip
        let onScreen = CGPoint(x: (point.x - clip.minX) * from, y: (point.y - clip.minY) * from)
        let animation = ZoomAnimation(
            from: from,
            to: PageLayout.clamp(target) / zoom,
            anchor: point,
            onScreen: onScreen,
            target: screen ?? onScreen,
            duration: isOnScreen ? duration : 0
        )
        _zoomStarted()
        scroll.animate(animation) { [weak self] in self?._bake(anchor: point, refits: refits) }
    }

    private func _anchorPageCenter(in clip: CGRect) -> CGPoint {
        let center = CGPoint(x: clip.midX, y: clip.midY)
        guard let index = _index(at: center) else { return center }
        let seen = frames[index].rect.intersection(clip)
        return seen.isNull ? center : CGPoint(x: seen.midX, y: seen.midY)
    }
}

extension DocumentView {
    func apply(_ key: RenderKey, duration: TimeInterval) {
        guard let model, generation == model.documentGeneration, let image = model.cache.image(for: key) else { return }
        switch key {
        case let .thumbnail(index):
            pages[index]?.thumbnail = image
        case let .detail(index, zoomMillis, scaleTag, pixels):
            throttle.rendered(page: index, duration: duration)
            guard let page = pages[index], zoomMillis == _zoomMillis, scaleTag == Self._scaleTag(scale) else { return }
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

    private func _screenJobs(
        _ shown: [PageFrame],
        needed: CGRect,
        extended: CGRect,
        bitmap: CGSize,
        scroll: DocumentScrollView,
        cache: RenderStore
    ) -> [RenderJob] {
        let now = CFAbsoluteTimeGetCurrent()
        if scroll.isDragging {
            throttle.scrolled(to: extended.origin, at: now)
        }
        let held = scroll.isLiveMagnifying || scroll.isAnimatingZoom || settleTimer != nil || (scroll.isDecelerating && !scroll.isDragging)
        var requests: [(area: CGFloat, request: RenderRequest)] = []
        for frame in shown {
            let target = held ? nil : scroll.isDragging ? throttle.target(for: frame.index, around: extended, at: now) : extended
            guard let target else {
                if let pending = pendingDetails[frame.index] {
                    requests.append((0, pending))
                }
                continue
            }
            let previous = pendingDetails[frame.index]?.key
            guard let request = _detail(for: frame, needed: needed, target: target, bitmap: bitmap, cache: cache) else { continue }
            if request.key != previous {
                throttle.redrew(page: frame.index, at: now)
            }
            requests.append((Self._area(frame, in: target), request))
        }
        return requests.sorted { $0.area > $1.area }.map { RenderJob(request: $0.request, priority: .screen) }
    }

    private func _thumbnailJobs(_ shown: [PageFrame], current: Int, sizes: [CGSize], cache: RenderStore) -> [RenderJob] {
        var indices = [current, current - 1, current + 1].filter { sizes.indices.contains($0) }
        for frame in shown where !indices.contains(frame.index) {
            indices.append(frame.index)
        }
        return indices.compactMap { index in
            guard cache.image(for: .thumbnail(page: index)) == nil, !_detailed(index) else { return nil }
            var request = RenderRequest.thumbnail(page: index, size: sizes[index], box: RenderRequest.thumbnailBox, scale: scale)
            request.space = renderSpace
            return RenderJob(request: request, priority: .thumbnail)
        }
    }

    private func _detailed(_ index: Int) -> Bool {
        pendingDetails[index] != nil || pages[index]?.detailKey != nil
    }

    private func _detail(for frame: PageFrame, needed: CGRect, target: CGRect, bitmap: CGSize, cache: RenderStore) -> RenderRequest? {
        guard let page = pages[frame.index] else { return nil }
        let wanted = frame.rect.intersection(needed)
        let seen = (wanted.isNull ? frame.rect.intersection(target) : wanted).offsetBy(dx: -frame.rect.minX, dy: -frame.rect.minY)
        let scaleTag = Self._scaleTag(scale)
        if page.detailCovers(seen, zoomMillis: _zoomMillis, scaleTag: scaleTag) {
            pendingDetails[frame.index] = nil
            return nil
        }
        if let pending = pendingDetails[frame.index],
           case let .detail(_, zoomMillis, pendingScale, _) = pending.key,
           zoomMillis == _zoomMillis, pendingScale == scaleTag, pending.rect.insetBy(dx: -1, dy: -1).contains(seen)
        {
            return pending
        }
        guard var request = RenderRequest.detail(page: frame, visible: target, bitmap: bitmap, zoom: zoom, scale: scale)
        else { return nil }
        request.space = renderSpace
        if let image = cache.image(for: request.key) {
            page.setDetail(image, key: request.key, rect: request.rect)
            pendingDetails[frame.index] = nil
            return nil
        }
        if let hit = cache.details.covering(seen, page: frame.index, zoomMillis: _zoomMillis, scaleTag: scaleTag, scale: scale) {
            page.setDetail(hit.image, key: hit.key, rect: hit.rect)
            pendingDetails[frame.index] = nil
            return nil
        }
        pendingDetails[frame.index] = request
        return request
    }

    private func _adopt(scale newScale: CGFloat, cache: RenderStore) {
        guard newScale != scale else { return }
        scale = newScale
        cache.thumbnails.removeAll { _ in true }
        for page in pages.values {
            page.thumbnail = nil
        }
    }
}

extension DocumentView {
    func navigate(_ key: KeyCommand) -> Bool {
        switch key {
        case .move(.up, extend: false): _step(CGVector(dx: 0, dy: -1))
        case .move(.down, extend: false): _step(CGVector(dx: 0, dy: 1))
        case .move(.left, extend: false): _step(CGVector(dx: -1, dy: 0))
        case .move(.right, extend: false): _step(CGVector(dx: 1, dy: 0))
        case .pageUp: scrollScreen(-1)
        case .pageDown: scrollScreen(1)
        case .home: _reveal(0)
        case .end: _reveal(max((model?.pageCount ?? 0) - 1, 0))
        default: return false
        }
        return true
    }

    private func _step(_ direction: CGVector) {
        guard let scroll = scroller else { return }
        let visible = seen
        guard (direction.dx == 0 ? bounds.height - visible.height : bounds.width - visible.width) > 1 else {
            _turn(Int(direction.dx + direction.dy))
            return
        }
        let line = scroll.lineScroll * Self.arrowLines
        let origin = scroll.clip.origin
        scroll.scrollClip(to: CGPoint(x: origin.x + direction.dx * line, y: origin.y + direction.dy * line))
    }

    func canScrollScreen(_ step: Int) -> Bool {
        guard let model, scroller != nil else { return false }
        return model.canMoveScreen(step, in: _viewport)
    }

    func scrollScreen(_ step: Int) {
        guard let model, let scroll = scroller else { return }
        let clip = scroll.clip
        switch model.screenMove(step, in: _viewport) {
        case let .scroll(delta): scroll.scrollClip(to: CGPoint(x: clip.minX, y: clip.minY + delta))
        case let .page(page, end): _reveal(page, end: end, push: true)
        case nil: break
        }
    }

    func turn(by delta: CGFloat) -> Bool {
        delta != 0 && _turn(delta < 0 ? 1 : -1)
    }

    func turnPage(by delta: CGVector) -> Bool {
        guard model?.display != .continuous else { return false }
        let visible = seen
        return bounds.height - visible.height <= 1 && turn(by: delta.dy) || bounds.width - visible.width <= 1 && turn(by: delta.dx)
    }

    @discardableResult
    private func _turn(_ step: Int) -> Bool {
        guard let page = model?.page(turning: step) else { return false }
        _reveal(page, end: step < 0)
        return true
    }

    private func _reveal(_ page: Int, end: Bool = false, push: Bool = false) {
        guard let model else { return }
        if push {
            model.go(to: page, end: end)
        } else {
            model.reveal(page: page, end: end)
        }
        sync(to: model)
    }
}

extension DocumentView {
    func canRun(_ command: PageCommand) -> Bool {
        if let editor = model?.editor, editor.tool.can(command, editor: editor) { return true }
        return command == .copy && model?.editor?.selectTool.selection != nil
    }

    @discardableResult
    func run(_ command: PageCommand) -> Bool {
        guard let editor = model?.editor, editor.tool.can(command, editor: editor) else { return false }
        editor.tool.perform(command, editor: editor)
        return true
    }

    func copySelection() {
        guard !run(.copy) else { return }
        model?.editor?.selectTool.copy()
    }

    #if os(macOS)
    static let pastePlain = #selector(pasteAsPlainText(_:))
    #else
    static let pastePlain = #selector(pasteAndMatchStyle(_:))
    #endif

    static let edits: [Selector: PageCommand] = [
        #selector(cut(_:)): .cut, #selector(copy(_:)): .copy, #selector(paste(_:)): .paste,
        pastePlain: .pasteAndMatchStyle, #selector(duplicate(_:)): .duplicate, #selector(delete(_:)): .delete,
        #selector(selectAll(_:)): .selectAll
    ]
}

extension DocumentView {
    var editor: DocumentEditor? {
        model?.editor
    }

    var isZooming: Bool {
        scroller?.isAnimatingZoom == true
    }

    func page(near point: CGPoint) -> (view: PageView, spot: (index: Int, point: CGPoint))? {
        guard let spot = locate(point), let view = pages[spot.index] else { return nil }
        return (view, spot)
    }
}

@MainActor
protocol PinchHidden: PlatformView {}

extension DocumentView: PageHosting {
    var topLeft: (index: Int, point: CGPoint)? {
        locate(_viewport.origin)
    }

    var currentPage: Int? {
        model?.currentPage
    }

    var visibleCenter: (index: Int, point: CGPoint)? {
        let visible = seen
        guard let index = _index(at: CGPoint(x: visible.midX, y: visible.midY)) else { return nil }
        let frame = frames[index].rect
        let seen = frame.intersection(visible)
        let center = seen.isNull ? CGPoint(x: frame.midX, y: frame.midY) : CGPoint(x: seen.midX, y: seen.midY)
        return locate(center)
    }

    var fitWidthZoom: CGFloat? {
        model?.fitWidthZoom
    }

    func point(of event: PointerEvent, on page: Int) -> CGPoint? {
        locate(event.location, on: page)?.point
    }

    func windowPoint(_ point: CGPoint, on page: Int) -> CGPoint? {
        viewRect(CGRect(origin: point, size: .zero), page: page).map { convert($0.origin, to: nil) }
    }

    func visibleRect(on page: Int) -> CGRect? {
        guard let frame = frames[page: page]?.rect, let pdf = model?.editor?.doc.page(at: page) else { return nil }
        let seen = frame.intersection(seen)
        guard !seen.isNull else { return nil }
        return PageGeometry(page: pdf, zoom: zoom).pageRect(seen.offsetBy(dx: -frame.minX, dy: -frame.minY))
    }

    func host(_ view: PlatformView, over rect: CGRect, page: Int) {
        hosted.removeAll { $0.view === view }
        hosted.append((view, page, rect))
        if view.superview !== self {
            addSubview(view)
        }
        _place(view, page: page, rect: rect)
    }

    func unhost(_ view: PlatformView, refocus: Bool) {
        hosted.removeAll { $0.view === view }
        let focused = refocus && hasFocus(in: view)
        view.removeFromSuperview()
        if focused { takeFocus() }
    }
}
