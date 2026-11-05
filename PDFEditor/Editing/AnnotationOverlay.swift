import CoreImage
#if os(macOS)
import AppKit
#else
import UIKit
#endif

extension PlatformView {
    var renderSpace: CGColorSpace {
        #if os(macOS)
        return window?.colorSpace?.cgColorSpace ?? CGDisplayCopyColorSpace(CGMainDisplayID())
        #else
        let name = traitCollection.displayGamut == .P3 ? CGColorSpace.displayP3 : CGColorSpace.sRGB
        return CGColorSpace(name: name) ?? CGColorSpaceCreateDeviceRGB()
        #endif
    }
}

class PageLayer: LayerView {
    #if os(macOS)
    override var isFlipped: Bool {
        true
    }
    #endif

    override init(frame frameRect: CGRect) {
        super.init(frame: frameRect)
        #if os(macOS)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        #else
        isUserInteractionEnabled = false
        isOpaque = false
        #endif
    }

    required init?(coder: NSCoder) {
        nil
    }

    #if os(macOS)
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
    #endif
}

class PageCanvas: PageLayer {
    var isPending: Bool {
        false
    }

    var isBlank: Bool {
        false
    }

    #if os(macOS)
    override var wantsUpdateLayer: Bool {
        true
    }

    override func updateLayer() {
        guard !isPending else { return }
        layer?.contents = isBlank ? nil : _image()
    }
    #else
    override func display(_ layer: CALayer) {
        guard !isPending else { return }
        layer.contents = present(isBlank ? nil : _image())
    }

    func present(_ image: CGImage?) -> CGImage? {
        image
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previous) { setNeedsDisplay() }
    }
    #endif

    func paint(in context: CGContext) {}

    private func _image() -> CGImage? {
        guard window != nil else { return nil }
        let scale = backingScale
        let width = Int((bounds.width * scale).rounded())
        let height = Int((bounds.height * scale).rounded())
        guard width > 0, height > 0, let context = CGContext.render(width: width, height: height, space: renderSpace, alpha: true)
        else { return nil }
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: 0, y: -bounds.height)
        #if os(macOS)
        effectiveAppearance.performAsCurrentDrawingAppearance { paint(in: context) }
        #else
        traitCollection.performAsCurrent { paint(in: context) }
        guard !context.isClear else { return nil }
        #endif
        return context.makeImage()
    }
}

final class AnnotationOverlay: PageCanvas {
    private struct _Geometry {
        let frame: CGRect
        let origin: CGPoint
        let zoom: CGFloat
    }

    var page: Page? {
        didSet { needsDisplay = true }
    }

    weak var editor: DocumentEditor?
    private(set) var zoom: CGFloat = 1
    private(set) var origin: CGPoint = .zero
    let blend = BlendOverlay()
    let under = MarkOverlay(.under)
    let marks = MarkOverlay(.search)
    let decor = MarkOverlay(.tool)
    private var pending: _Geometry?
    private var link: FrameLink?

    #if os(iOS)
    var theme = Theme.day {
        didSet { if theme != oldValue { setNeedsDisplay() } }
    }
    #endif

    override var isPending: Bool {
        pending != nil
    }

    override var isBlank: Bool {
        page.map { isEmpty($0, multiplied: false) } ?? true
    }

    #if os(macOS)
    override var needsDisplay: Bool {
        willSet {
            guard newValue else { return }
            blend.needsDisplay = true
            under.needsDisplay = true
            marks.needsDisplay = true
            decor.needsDisplay = true
        }
    }
    #else
    override func setNeedsDisplay() {
        super.setNeedsDisplay()
        [blend, under, marks, decor].forEach { $0.setNeedsDisplay() }
    }
    #endif

    private var _followers: [PlatformView] {
        #if os(macOS)
        return [blend]
        #else
        return [blend, under, marks, decor]
        #endif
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

    func show(_ frame: CGRect, origin: CGPoint, zoom: CGFloat) {
        let waiting = pending != nil
        pending = _Geometry(frame: frame, origin: origin, zoom: zoom)
        guard !waiting else { return }
        if zoom != self.zoom, !frame.isEmpty, backingLayer?.contents != nil {
            link = FrameLink(self, tick: _refresh)
        } else {
            _apply(redraw: false)
        }
    }

    #if os(macOS)
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        _moved()
    }
    #else
    override func didMoveToWindow() {
        super.didMoveToWindow()
        _moved()
    }
    #endif

    private func _moved() {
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
        _followers.forEach { $0.frame = scaled }
    }

    private func _apply(redraw: Bool) {
        guard let next = pending else { return }
        pending = nil
        guard redraw || frame != next.frame || origin != next.origin || zoom != next.zoom else { return }
        frame = next.frame
        _followers.forEach { $0.frame = next.frame }
        (origin, zoom) = (next.origin, next.zoom)
        needsDisplay = true
    }

    override func paint(in context: CGContext) {
        if let page { draw(page, multiplied: false, in: context) }
    }

    #if os(iOS)
    override func present(_ image: CGImage?) -> CGImage? {
        image.flatMap(theme.apply)
    }
    #endif

    func drawAll(_ page: Page, over rect: CGRect, scale: CGFloat, height: CGFloat, in context: CGContext) {
        context.saveGState()
        context.translateBy(x: 0, y: height)
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: origin.x - rect.minX, y: origin.y - rect.minY)
        for multiplied in [false, true] {
            context.saveGState()
            context.setBlendMode(multiplied ? .multiply : .normal)
            draw(page, multiplied: multiplied, in: context)
            context.restoreGState()
        }
        context.restoreGState()
    }

    func isEmpty(_ page: Page, multiplied: Bool) -> Bool {
        _art(page, multiplied: multiplied).annots.isEmpty
    }

    func draw(_ page: Page, multiplied: Bool, in context: CGContext) {
        guard let editor else { return }
        context.translateBy(x: -origin.x, y: -origin.y)
        context.concatenate(PageGeometry(page: page, zoom: zoom).toView)
        let (annots, previews) = _art(page, multiplied: multiplied)
        let dirty = editor.dirty
        context.saveGState()
        context.clip(to: page.cropBox)
        var run: [Annot] = []
        func flush() {
            for part in editor.renderer.parts(run) {
                switch part {
                case let .page(page): AppearanceRenderer.draw(page, in: context)
                case let .missing(annots): annots.forEach { Self._paint(AnnotationArt.drawer(for: $0), in: context) }
                }
            }
            run = []
        }
        for annot in annots {
            let live = previews.contains(annot) || dirty.contains(annot.num)
            if let draw = live ? AnnotationArt.drawer(for: annot) : nil {
                flush()
                Self._paint(draw, in: context)
            } else {
                run.append(annot)
            }
        }
        flush()
        context.restoreGState()
    }

    private func _art(_ page: Page, multiplied: Bool) -> (annots: [Annot], previews: [Annot]) {
        guard let tool = editor?.tool else { return ([], []) }
        let previews = tool.previews(on: page)
        let annots = (page.annots + previews).filter { $0.isVisible && AnnotationArt.multiplies($0) == multiplied && !tool.hides($0) }
        return (annots, previews)
    }

    private static func _paint(_ draw: ((CGContext) -> Void)?, in context: CGContext) {
        context.saveGState()
        draw?(context)
        context.restoreGState()
    }
}

final class BlendOverlay: PageCanvas {
    weak var source: AnnotationOverlay?
    #if os(iOS)
    private(set) var image: CGImage?
    #endif

    override var isPending: Bool {
        source?.isPending ?? false
    }

    override var isBlank: Bool {
        guard let source, let page = source.page else { return true }
        return source.isEmpty(page, multiplied: true)
    }

    override init(frame frameRect: CGRect) {
        super.init(frame: frameRect)
        #if os(macOS)
        layer?.compositingFilter = CIFilter(name: "CIMultiplyBlendMode")
        #endif
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func paint(in context: CGContext) {
        guard let source, let page = source.page else { return }
        source.draw(page, multiplied: true, in: context)
    }

    #if os(iOS)
    override func present(_ image: CGImage?) -> CGImage? {
        guard image != nil || self.image != nil else { return nil }
        self.image = image
        source?.marks.setNeedsDisplay()
        return nil
    }
    #endif
}

#if os(macOS)
typealias MarkCanvas = PageLayer
#else
typealias MarkCanvas = PageCanvas
#endif

final class MarkOverlay: MarkCanvas {
    enum Kind {
        case under
        case search
        case tool
    }

    weak var source: AnnotationOverlay?
    private let kind: Kind
    #if os(iOS)
    private(set) var image: CGImage?
    var finish: ((CGImage?) -> CGImage?)?
    #endif

    var zoom: CGFloat = 1 {
        didSet {
            if zoom != oldValue { needsDisplay = true }
        }
    }

    init(_ kind: Kind) {
        self.kind = kind
        super.init(frame: .zero)
        #if os(macOS)
        if kind == .search { layer?.compositingFilter = CIFilter(name: "CIMultiplyBlendMode") }
        #endif
    }

    required init?(coder: NSCoder) {
        nil
    }

    #if os(macOS)
    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        _draw(in: context)
    }
    #else
    override var isPending: Bool {
        source?.isPending ?? false
    }

    override func paint(in context: CGContext) {
        let origin = source?.origin ?? .zero
        context.translateBy(x: -origin.x, y: -origin.y)
        _draw(in: context)
    }

    override func present(_ image: CGImage?) -> CGImage? {
        self.image = image
        return finish.map { $0(image) } ?? image
    }
    #endif

    private func _draw(in context: CGContext) {
        guard let page = source?.page, let editor = source?.editor else { return }
        context.concatenate(PageGeometry(page: page, zoom: zoom).toView)
        switch kind {
        case .under:
            editor.tool.drawUnder(on: page, zoom: zoom, in: context)
        case .search:
            guard let index = page.index else { return }
            context.clip(to: page.cropBox)
            context.setFillColor(PlatformColor.findHighlight.withAlphaComponent(0.45).cgColor)
            context.fill(editor.search.marks(on: index))
            context.setFillColor(PlatformColor.findHighlight.cgColor)
            context.fill(editor.search.focus(on: index))
            editor.tool.drawMarks(on: page, zoom: zoom, active: window?.isKeyWindow == true, in: context)
        case .tool:
            editor.tool.draw(on: page, zoom: zoom, in: context)
            if editor.tool !== editor.pointer { editor.pointer.drawSelection(on: page, zoom: zoom, in: context) }
        }
    }
}

#if os(iOS)
private extension CGContext {
    var isClear: Bool {
        guard let data else { return false }
        let count = bytesPerRow * height
        return data.load(as: UInt8.self) == 0 && memcmp(data, data + 1, count - 1) == 0
    }
}
#endif
