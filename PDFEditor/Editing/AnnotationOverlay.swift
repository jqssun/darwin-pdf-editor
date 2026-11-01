import AppKit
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

    override var isFlipped: Bool {
        true
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let page, let context = NSGraphicsContext.current?.cgContext else { return }
        let geometry = PageGeometry(page: page, zoom: zoom)
        context.concatenate(geometry.toView)
        for annotation in page.annotations where annotation.shouldDisplay && annotation.type != "Popup" {
            annotation.draw(with: .cropBox, in: context)
        }
        editor?.tool.draw(on: page, zoom: zoom, in: context)
    }
}
