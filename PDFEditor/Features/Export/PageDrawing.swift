import CoreGraphics

@MainActor
struct PageDrawing {
    private static let blends = [
        "Normal",
        "Multiply",
        "Screen",
        "Overlay",
        "Darken",
        "Lighten",
        "ColorDodge",
        "ColorBurn",
        "SoftLight",
        "HardLight",
        "Difference",
        "Exclusion",
        "Hue",
        "Saturation",
        "Color",
        "Luminosity"
    ]

    let doc: Doc
    private let renderer: AppearanceRenderer
    private let content: CGPDFDocument?

    init(editor: DocumentEditor) {
        doc = editor.doc
        renderer = editor.renderer
        content = CGPDFDocument.open(editor.store.data(), password: editor.doc.password)
    }

    static func pixels(of page: Page, scale: CGFloat) -> (width: Int, height: Int) {
        let size = page.displaySize
        return (Int((size.width * scale).rounded(.up)), Int((size.height * scale).rounded(.up)))
    }

    func draw(_ page: Page, printing: Bool = false, in context: CGContext) {
        Self._paint(page, in: context) {
            if let index = page.index, let source = content?.page(at: index + 1) { context.drawPDFPage(source) }
            Self._annotations(page, with: renderer, printing: printing, in: context)
        }
    }

    static func annotate(_ page: Page, with renderer: AppearanceRenderer, in context: CGContext) {
        _paint(page, in: context) { _annotations(page, with: renderer, printing: false, in: context) }
    }

    private static func _paint(_ page: Page, in context: CGContext, _ body: () -> Void) {
        context.saveGState()
        context.concatenate(page.transform)
        context.clip(to: page.cropBox)
        body()
        context.restoreGState()
    }

    private static func _annotations(_ page: Page, with renderer: AppearanceRenderer, printing: Bool, in context: CGContext) {
        for annot in page.annots where printing ? annot.isPrintable && annot.subtype != "Popup" : annot.isVisible {
            context.saveGState()
            let mode = annot.blend.flatMap { Self.blends.firstIndex(of: $0) }.flatMap { CGBlendMode(rawValue: Int32($0)) }
            if let mode {
                context.setBlendMode(mode)
                context.beginTransparencyLayer(auxiliaryInfo: nil)
            }
            if !renderer.draw(annot, in: context) { AnnotationArt.drawer(for: annot)?(context) }
            if mode != nil { context.endTransparencyLayer() }
            context.restoreGState()
        }
    }

    func image(_ page: Page, scale: CGFloat) -> CGImage? {
        let size = Self.pixels(of: page, scale: scale)
        guard let context = CGContext.paper(width: size.width, height: size.height) else { return nil }
        context.scaleBy(x: scale, y: scale)
        draw(page, in: context)
        return context.makeImage()
    }
}
