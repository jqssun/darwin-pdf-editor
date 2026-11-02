import AppKit
import CoreImage
import PDFKit

final class AnnotationOverlay: NSView {
    var page: PDFPage? {
        didSet { needsDisplay = true }
    }

    weak var editor: DocumentEditor?

    var zoom: CGFloat = 1 {
        didSet {
            if zoom != oldValue { needsDisplay = true }
        }
    }

    /// sibling below overlay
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

    func draw(_ page: PDFPage, multiplied: Bool, in context: CGContext) {
        context.concatenate(PageGeometry(page: page, zoom: zoom).toView)
        if !multiplied { editor?.tool.drawUnder(on: page, zoom: zoom, in: context) }
        for annotation in page.annotations + (editor?.tool.previews(on: page) ?? [])
            where annotation.shouldDisplay && annotation.type != "Popup" && annotation.multiplies == multiplied
            && editor?.tool.hides(annotation) != true
        {
            annotation.draw(with: .cropBox, in: context)
        }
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
