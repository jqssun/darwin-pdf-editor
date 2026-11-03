import AppKit
import CoreImage

final class AnnotationOverlay: NSView {
    var page: Page? {
        didSet { needsDisplay = true }
    }

    weak var editor: DocumentEditor?

    var zoom: CGFloat = 1 {
        didSet {
            if zoom != oldValue { needsDisplay = true }
        }
    }

    var origin: CGPoint = .zero {
        didSet {
            if origin != oldValue { needsDisplay = true }
        }
    }

    let blend = BlendOverlay()

    override var needsDisplay: Bool {
        willSet {
            if newValue { blend.needsDisplay = true }
        }
    }

    override var isFlipped: Bool {
        true
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        blend.source = self
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let page, let context = NSGraphicsContext.current?.cgContext else { return }
        draw(page, multiplied: false, in: context)
        editor?.tool.draw(on: page, zoom: zoom, in: context)
    }

    func draw(_ page: Page, multiplied: Bool, in context: CGContext) {
        guard let editor else { return }
        context.translateBy(x: -origin.x, y: -origin.y)
        context.concatenate(PageGeometry(page: page, zoom: zoom).toView)
        if !multiplied { editor.tool.drawUnder(on: page, zoom: zoom, in: context) }
        let previews = editor.tool.previews(on: page)
        let dirty = editor.dirty
        context.saveGState()
        context.clip(to: page.cropBox)
        if multiplied, let index = page.index {
            context.setFillColor(NSColor.findHighlightColor.withAlphaComponent(0.45).cgColor)
            context.fill(editor.search.marks(on: index))
            context.setFillColor(NSColor.findHighlightColor.cgColor)
            context.fill(editor.search.focus(on: index))
        }
        for annot in page.annots + previews
            where annot.isVisible && AnnotationArt.multiplies(annot) == multiplied && !editor.tool.hides(annot)
        {
            context.saveGState()
            let live = previews.contains(annot) || dirty.contains(annot.num)
            if let draw = live ? AnnotationArt.drawer(for: annot) : nil {
                draw(context)
            } else if !editor.renderer.draw(annot, in: context) {
                AnnotationArt.drawer(for: annot)?(context)
            }
            context.restoreGState()
        }
        context.restoreGState()
    }
}

final class BlendOverlay: NSView {
    weak var source: AnnotationOverlay?

    override var isFlipped: Bool {
        true
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        layer?.compositingFilter = CIFilter(name: "CIMultiplyBlendMode")
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let source, let page = source.page, let context = NSGraphicsContext.current?.cgContext else { return }
        source.draw(page, multiplied: true, in: context)
    }
}
