import CoreGraphics

@MainActor
struct PageDrawing {
    let doc: Doc
    private let renderer: AppearanceRenderer
    let content: CGPDFDocument?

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
        Self.paint(page.transform, crop: page.cropBox, in: context) {
            if let index = page.index, let source = content?.page(at: index + 1) { context.drawPDFPage(source) }
            Self._annotations(page, with: renderer, printing: printing, in: context)
        }
    }

    static func prints(_ annot: Annot) -> Bool {
        annot.isPrintable && annot.subtype != "Popup"
    }

    nonisolated static func paint(_ transform: CGAffineTransform, crop: CGRect?, in context: CGContext, _ body: () -> Void) {
        context.saveGState()
        context.concatenate(transform)
        if let crop { context.clip(to: crop) }
        body()
        context.restoreGState()
    }

    private static func _annotations(_ page: Page, with renderer: AppearanceRenderer, printing: Bool, in context: CGContext) {
        draw(layers(page, with: renderer, printing: printing), in: context)
    }

    static func layers(_ page: Page, with renderer: AppearanceRenderer, printing: Bool) -> [(blend: BlendMode, paint: Paint)] {
        page.annots.filter { printing ? prints($0) : $0.isVisible }.map { annot in
            (annot.blend, renderer.page(for: annot).map(Paint.init) ?? .art(AnnotationArt.drawer(for: annot) ?? { _ in }))
        }
    }

    nonisolated static func draw(_ layers: [(blend: BlendMode, paint: Paint)], in context: CGContext) {
        for (blend, paint) in layers {
            context.saveGState()
            context.blending(blend) { paint.draw(in: context) }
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
