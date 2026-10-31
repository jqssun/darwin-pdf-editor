import AppKit
import SwiftUI

final class DisplayToken: @unchecked Sendable {
    weak var view: DocumentView?
    private let lock = NSLock()
    private var pending: CGRect?
    private var scheduled = false

    func invalidate(_ rect: CGRect) {
        lock.lock()
        pending = pending?.union(rect) ?? rect
        let shouldSchedule = !scheduled
        scheduled = true
        lock.unlock()
        guard shouldSchedule else { return }
        DispatchQueue.main.async { [self] in
            _deliver()
        }
    }

    private func _deliver() {
        lock.lock()
        let rect = pending
        pending = nil
        scheduled = false
        lock.unlock()
        guard let rect else { return }
        MainActor.assumeIsolated {
            view?.setNeedsDisplay(rect)
        }
    }
}

final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposedBounds)
        guard let size = documentView?.frame.size else { return rect }
        if rect.width > size.width {
            rect.origin.x = (size.width - rect.width) / 2
        }
        if rect.height > size.height {
            rect.origin.y = (size.height - rect.height) / 2
        }
        return rect
    }
}

final class DocumentScrollView: NSScrollView {
    var onViewportChange: (() -> Void)?
    private(set) var isLiveMagnifying = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        contentView = CenteringClipView()
        allowsMagnification = true
        minMagnification = TileGrid.minZoom
        maxMagnification = TileGrid.maxZoom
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

    @objc private func _beginLiveMagnify() {
        isLiveMagnifying = true
    }

    @objc private func _endLiveMagnify() {
        isLiveMagnifying = false
        onViewportChange?()
    }
}

final class DocumentView: NSView {
    private var model: ReaderModel?
    private let display = DisplayToken()
    private var levels = TileLevels()
    private var generation: Int?
    private var visibleKeys: [TileKey] = []
    private var syncedZoom: CGFloat?
    private var reportScheduled = false

    override var isFlipped: Bool {
        true
    }

    override var isOpaque: Bool {
        true
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        display.view = self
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

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
        guard let model, let context = NSGraphicsContext.current?.cgContext else { return }
        let hairline = 1 / (enclosingScrollView?.magnification ?? 1)
        for frame in TileGrid.intersectingFrames(model.frames, region: dirtyRect) {
            NSColor.white.setFill()
            frame.rect.fill()
            if let level = levels.current {
                for tile in TileGrid.requests(frames: [frame], viewport: dirtyRect, level: level, outset: 0) {
                    _draw(tile, model: model, in: context)
                }
            }
            NSColor.separatorColor.setStroke()
            let border = NSBezierPath(rect: frame.rect.insetBy(dx: hairline / 2, dy: hairline / 2))
            border.lineWidth = hairline
            border.stroke()
        }
    }

    func sync(to model: ReaderModel) {
        self.model = model
        guard let scroll = enclosingScrollView as? DocumentScrollView else { return }
        if frame.size != model.contentSize {
            setFrameSize(model.contentSize)
            needsDisplay = true
        }
        if syncedZoom != model.zoom, !scroll.isLiveMagnifying {
            syncedZoom = model.zoom
            let visible = visibleRect
            scroll.setMagnification(model.zoom, centeredAt: CGPoint(x: visible.midX, y: visible.midY))
        }
        if let page = model.consumeReveal() {
            _scrollTo(page: page, in: scroll)
        }
        if generation != model.documentGeneration {
            viewportChanged()
        }
    }

    func viewportChanged() {
        guard let model, let scroll = enclosingScrollView as? DocumentScrollView, let window else { return }
        model.viewportWidth = scroll.contentSize.width
        _scheduleReport()
        // level settles when gesture ends
        guard !scroll.isLiveMagnifying else { return }
        if generation != model.documentGeneration {
            generation = model.documentGeneration
            levels = TileLevels()
            visibleKeys = []
            needsDisplay = true
        }
        _move(to: TileLevel(zoom: scroll.magnification, backingScale: window.backingScaleFactor), model: model)
        _schedule(model)
    }

    private func _move(to level: TileLevel, model: ReaderModel) {
        guard level != levels.current else { return }
        let sharp = !visibleKeys.isEmpty && visibleKeys.allSatisfy { model.cache.image(forExact: $0) != nil }
        levels.move(to: level, currentIsSharp: sharp)
        model.cache.removeLevels(except: levels.kept)
        setNeedsDisplay(visibleRect)
    }

    private func _schedule(_ model: ReaderModel) {
        guard let scheduler = model.scheduler, let level = levels.current else { return }
        let visible = visibleRect
        let sharp = TileGrid.requests(frames: model.frames, viewport: visible, level: level, outset: 0)
        let around = TileGrid.requests(frames: model.frames, viewport: visible, level: level, outset: level.tileSide)
        visibleKeys = sharp.map(\.key)
        let covered = Set(sharp.filter { _backdropCovers($0, model: model) }.map(\.key))
        let display = display
        scheduler.note(visible: sharp, prefetch: around, additionalFallbacks: covered) { rect in
            display.invalidate(rect)
        }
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
        guard let model, let scroll = enclosingScrollView, !model.frames.isEmpty else { return }
        if scroll.magnification != syncedZoom {
            model.setZoom(scroll.magnification)
            syncedZoom = model.zoom
        }
        let probe = visibleRect.minY + TileGrid.margin
        model.noteVisiblePage(TileGrid.frameIndex(containingY: probe, frames: model.frames) ?? model.frames.count - 1)
    }

    private func _scrollTo(page: Int, in scroll: NSScrollView) {
        guard let model, model.frames.indices.contains(page) else { return }
        let clip = scroll.contentView
        var bounds = clip.bounds
        bounds.origin.y = model.frames[page].rect.minY - TileGrid.margin
        clip.scroll(to: clip.constrainBoundsRect(bounds).origin)
        scroll.reflectScrolledClipView(clip)
    }

    private func _backdrop(under tile: TileRequest, frames: [PageFrame]) -> [TileRequest] {
        guard let backdrop = levels.backdrop else { return [] }
        return TileGrid.requests(frames: frames, viewport: tile.rect, level: backdrop, outset: 0)
    }

    private func _backdropCovers(_ tile: TileRequest, model: ReaderModel) -> Bool {
        let tiles = _backdrop(under: tile, frames: model.frames)
        return !tiles.isEmpty && tiles.allSatisfy { model.cache.image(for: $0.key) != nil }
    }

    private func _draw(_ tile: TileRequest, model: ReaderModel, in context: CGContext) {
        if let image = model.cache.image(for: tile.key) {
            _blit(image, into: tile.rect, context)
            return
        }
        context.saveGState()
        context.clip(to: _pixelAligned(tile.rect, context))
        for old in _backdrop(under: tile, frames: model.frames) {
            if let image = model.cache.image(for: old.key) {
                _blit(image, into: old.rect, context)
            }
        }
        context.restoreGState()
    }

    private func _blit(_ image: CGImage, into rect: CGRect, _ context: CGContext) {
        let target = _pixelAligned(rect, context)
        context.saveGState()
        context.translateBy(x: target.minX, y: target.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(origin: .zero, size: target.size))
        context.restoreGState()
    }

    private func _pixelAligned(_ rect: CGRect, _ context: CGContext) -> CGRect {
        let device = context.convertToDeviceSpace(rect)
        let minX = device.minX.rounded()
        let minY = device.minY.rounded()
        let aligned = CGRect(x: minX, y: minY, width: device.maxX.rounded() - minX, height: device.maxY.rounded() - minY)
        return context.convertToUserSpace(aligned)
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
        return scroll
    }

    func updateNSView(_ scroll: DocumentScrollView, context: Context) {
        (scroll.documentView as? DocumentView)?.sync(to: model)
    }
}
