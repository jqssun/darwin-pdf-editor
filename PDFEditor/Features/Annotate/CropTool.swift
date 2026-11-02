import AppKit

@MainActor
final class CropTool: PageTool, ImageCropDelegate {
    let annotation: Annot
    let crop: ImageCrop
    private let image: CGImage

    init?(_ annot: Annot, index: Int, editor: DocumentEditor) {
        guard let page = annot.page, let image = ImageStamp.image(of: annot)?.turned(annot.rotation) else { return nil }
        annotation = annot
        self.image = image
        crop = ImageCrop(annot.rect, on: page, index: index, editor: editor)
        crop.delegate = self
    }

    var cursor: NSCursor {
        .arrow
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        crop.begin(hit)
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {
        crop.drag(hit, editor: editor)
    }

    func end(_ hit: PageHit, editor: DocumentEditor) {
        crop.end(hit, editor: editor)
    }

    func command(_ selector: Selector, editor: DocumentEditor) -> Bool {
        crop.command(selector, editor: editor)
    }

    func hides(_ annotation: Annot) -> Bool {
        annotation == self.annotation
    }

    func deactivate(editor: DocumentEditor) {
        if crop.close(editor: editor) {
            _apply(editor: editor)
        }
        editor.redraw(page: crop.index)
    }

    func draw(on page: Page, zoom: CGFloat, in context: CGContext) {
        guard page == annotation.page else { return }
        crop.draw(zoom: zoom, in: context) { context.draw(image, in: $0) }
    }

    func cropCommitted(_ crop: ImageCrop, editor: DocumentEditor) {
        _apply(editor: editor)
        _finish(editor: editor)
    }

    func cropCancelled(_ crop: ImageCrop, editor: DocumentEditor) {
        _finish(editor: editor)
    }

    func cropDeleted(_ crop: ImageCrop, editor: DocumentEditor) {
        _finish(editor: editor)
        editor.pointer.delete(editor: editor)
    }

    static func cropped(_ image: CGImage, frame: CGRect, crop: CGRect) -> CGImage? {
        let unit = CGRect(
            x: (crop.minX - frame.minX) / frame.width,
            y: (crop.minY - frame.minY) / frame.height,
            width: crop.width / frame.width,
            height: crop.height / frame.height
        )
        return image.cropping(to: image.pixels(of: unit))
    }

    private func _apply(editor: DocumentEditor) {
        guard crop.changed else { return }
        let target = annotation
        let area = crop.area
        editor.perform(String(localized: "Crop Image")) {
            if crop.trimmed, let piece = Self.cropped(image, frame: crop.image, crop: area),
               let form = Appearance.form(area, in: editor.store, draw: { ImageSignature(image: piece).draw(in: area, context: $0) })
            {
                target.setAppearance(form)
            }
            target.rect = area
        }
    }

    private func _finish(editor: DocumentEditor) {
        editor.use(editor.pointer)
        editor.pointer.select(annotation, on: crop.index, editor: editor)
    }
}
