#if os(macOS)
import AppKit
#else
import UIKit
#endif

class PageCanvas: LayerView {
    #if os(iOS)
    var theme = Theme.day {
        didSet { if theme != oldValue { needsDisplay = true } }
    }

    var changed: (() -> Void)?
    var image: CGImage?
    var painted = false
    #endif

    var isPending: Bool {
        false
    }

    func painter() -> ((CGContext) -> Void)? {
        nil
    }

    var backing: Backing? {
        let scale = backingScale
        let width = Int((bounds.width * scale).rounded())
        let height = Int((bounds.height * scale).rounded())
        guard window != nil, width > 0, height > 0 else { return nil }
        return Backing(width: width, height: height, scale: scale, extent: bounds.height, space: renderSpace)
    }

    func render() -> CGImage? {
        guard let backing, let paint = painter(), let context = backing.context() else { return nil }
        return _image(painting: paint, in: context)
    }
}

final class AnnotationOverlay: PageCanvas {
    typealias Art = (annots: [Annot], previews: [Annot])

    private struct _Geometry {
        let frame: CGRect
        let origin: CGPoint
        let zoom: CGFloat
    }

    var page: Page? {
        didSet { redraw() }
    }

    weak var editor: DocumentEditor?
    private(set) var zoom: CGFloat = 1
    private(set) var origin: CGPoint = .zero
    let blend = BlendOverlay()
    let under = MarkOverlay(.under)
    let marks = MarkOverlay(.marks)
    let decor = DecorOverlay()
    private var pending: _Geometry?
    private var link: FrameLink?
    #if os(iOS)
    let shown = LayerView()
    let painting = Offload()
    var held: CGRect?
    #endif

    override var isPending: Bool {
        pending != nil
    }

    override init(frame frameRect: CGRect) {
        super.init(frame: frameRect)
        blend.source = self
        under.source = self
        marks.source = self
        decor.source = self
    }

    required init?(coder: NSCoder) {
        nil
    }

    func redraw() {
        needsDisplay = true
        blend.needsDisplay = true
        under.needsDisplay = true
        marks.needsDisplay = true
        decor.needsDisplay = true
    }

    func redrawCommitted() {
        _hold()
        redraw()
    }

    func redrawAnnotations() {
        needsDisplay = true
        blend.needsDisplay = true
        redrawTool(nil)
    }

    func redrawTool(_ rect: CGRect?) {
        decor.redraw(rect)
        under.redrawTool()
        marks.redrawTool()
    }

    func show(_ frame: CGRect, origin: CGPoint, zoom: CGFloat) {
        let waiting = pending != nil
        pending = _Geometry(frame: frame, origin: origin, zoom: zoom)
        guard !waiting else { return }
        if zoom != self.zoom, !frame.isEmpty, _shows {
            link = FrameLink(self, tick: _refresh)
        } else {
            _apply(redraw: false)
        }
    }

    func _moved() {
        if window == nil, link != nil { _refresh() }
    }

    private func _refresh() {
        link?.invalidate()
        link = nil
        _apply(redraw: true)
    }

    func rescale(by ratio: CGFloat) {
        let scaled = frame.applying(CGAffineTransform(scaleX: ratio, y: ratio))
        frame = scaled
        followers.forEach { $0.frame = scaled }
    }

    private func _apply(redraw: Bool) {
        guard let next = pending else { return }
        pending = nil
        guard redraw || frame != next.frame || origin != next.origin || zoom != next.zoom else { return }
        frame = next.frame
        followers.forEach { $0.frame = next.frame }
        (origin, zoom) = (next.origin, next.zoom)
        needsDisplay = true
        followers.forEach { $0.needsDisplay = true }
    }

    override func painter() -> ((CGContext) -> Void)? {
        guard let page else { return nil }
        let found = art(page, multiplied: false)
        return found.annots.isEmpty ? nil : { [self] in draw(page, art: found, in: $0) }
    }

    func drawAll(_ page: Page, over rect: CGRect, scale: CGFloat, height: CGFloat, in context: CGContext) {
        context.saveGState()
        context.translateBy(x: 0, y: height)
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: origin.x - rect.minX, y: origin.y - rect.minY)
        for multiplied in [false, true] {
            context.saveGState()
            context.setBlendMode(multiplied ? .multiply : .normal)
            draw(page, art: art(page, multiplied: multiplied), in: context)
            context.restoreGState()
        }
        context.restoreGState()
    }

    func art(_ page: Page, multiplied: Bool) -> Art {
        guard let tool = editor?.tool else { return ([], []) }
        let previews = tool.previews(on: page)
        let annots = (page.annots + previews).filter { $0.isVisible && AnnotationArt.multiplies($0) == multiplied && !tool.hides($0) }
        return (annots, previews)
    }

    func draw(_ page: Page, art: Art, in context: CGContext) {
        sketch(page, art: art)?.draw(in: context)
    }

    func sketch(_ page: Page, art: Art) -> Sketch? {
        guard let editor else { return nil }
        let dirty = editor.dirty
        var paints: [Paint] = []
        var run: [Annot] = []
        func flush() {
            for part in editor.renderer.parts(run) {
                switch part {
                case let .page(page): paints.append(Paint(page))
                case let .missing(annots): paints += annots.compactMap { AnnotationArt.drawer(for: $0).map(Paint.art) }
                }
            }
            run = []
        }
        for annot in art.annots {
            let live = art.previews.contains(annot) || dirty.contains(annot.num)
            if let draw = live ? AnnotationArt.drawer(for: annot) : nil {
                flush()
                paints.append(.art(draw))
            } else {
                run.append(annot)
            }
        }
        flush()
        return Sketch(origin: origin, map: PageGeometry(page: page, zoom: zoom).toView, crop: page.cropBox, paints: paints)
    }
}

final class BlendOverlay: PageCanvas {
    weak var source: AnnotationOverlay?

    override var isPending: Bool {
        source?.isPending ?? false
    }

    override func painter() -> ((CGContext) -> Void)? {
        guard let source, let page = source.page else { return nil }
        let found = source.art(page, multiplied: true)
        return found.annots.isEmpty ? nil : { source.draw(page, art: found, in: $0) }
    }
}

final class MarkOverlay: PageCanvas {
    weak var source: AnnotationOverlay?
    let kind: ToolLayer
    private var tooled = false

    var zoom: CGFloat = 1 {
        didSet {
            if zoom != oldValue { needsDisplay = true }
        }
    }

    init(_ kind: ToolLayer) {
        self.kind = kind
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) {
        nil
    }

    override var isPending: Bool {
        source?.isPending ?? false
    }

    func redrawTool() {
        guard let page = source?.page, let tool = source?.editor?.tool else { return }
        if tooled || tool.draws(kind, on: page) { needsDisplay = true }
    }

    override func painter() -> ((CGContext) -> Void)? {
        tooled = false
        guard let page = source?.page, let editor = source?.editor else { return nil }
        let tool = editor.tool
        tooled = tool.draws(kind, on: page)
        let (origin, zoom) = (frame.origin, self.zoom)
        let place = { (context: CGContext) in
            context.translateBy(x: -origin.x, y: -origin.y)
            context.concatenate(PageGeometry(page: page, zoom: zoom).toView)
        }
        switch kind {
        case .under:
            guard tooled else { return nil }
            return { context in
                place(context)
                tool.drawUnder(on: page, zoom: zoom, in: context)
            }
        case .marks:
            guard let index = page.index else { return nil }
            let (found, focus) = (editor.search.marks(on: index), editor.search.focus(on: index))
            guard tooled || !found.isEmpty || !focus.isEmpty else { return nil }
            let active = window?.isKeyWindow == true
            return { context in
                place(context)
                context.clip(to: page.cropBox)
                context.setFillColor(PlatformColor.findHighlight.withAlphaComponent(0.45).cgColor)
                context.fill(found)
                context.setFillColor(PlatformColor.findHighlight.cgColor)
                context.fill(focus)
                tool.drawMarks(on: page, zoom: zoom, active: active, in: context)
            }
        case .decor:
            return nil
        }
    }
}

final class DecorOverlay: LayerView {
    weak var source: AnnotationOverlay?

    var zoom: CGFloat = 1 {
        didSet {
            if zoom != oldValue { needsDisplay = true }
        }
    }

    var isPending: Bool {
        source?.isPending ?? false
    }

    var isBlank: Bool {
        guard let page = source?.page, let editor = source?.editor else { return true }
        let (tool, pointer) = (editor.tool, editor.pointer)
        return !tool.draws(.decor, on: page) && (tool === pointer || !pointer.draws(.decor, on: page))
    }

    func redraw(_ rect: CGRect?) {
        guard let rect, let page = source?.page, backingLayer?.contents != nil else { return needsDisplay = true }
        let local = PageGeometry(page: page, zoom: zoom).viewRect(rect).offsetBy(dx: -frame.minX, dy: -frame.minY)
        setNeedsDisplay(local.insetBy(dx: -2, dy: -2))
    }

    override func draw(_ dirtyRect: CGRect) {
        guard let context = CGContext.current, let page = source?.page, let editor = source?.editor else { return }
        context.translateBy(x: -frame.minX, y: -frame.minY)
        context.concatenate(PageGeometry(page: page, zoom: zoom).toView)
        editor.tool.draw(on: page, zoom: zoom, in: context)
        if editor.tool !== editor.pointer { editor.pointer.drawSelection(on: page, zoom: zoom, in: context) }
    }
}
