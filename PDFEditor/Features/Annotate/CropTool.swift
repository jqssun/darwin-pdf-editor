import AppKit
import PDFKit

@MainActor
final class CropTool: PageTool, ImageCropDelegate {
    let annotation: StyledAnnotation
    let crop: ImageCrop
    private let image: CGImage

    init?(_ annotation: PDFAnnotation, index: Int, editor: DocumentEditor) {
        guard let styled = annotation as? StyledAnnotation, let page = annotation.page,
              let image = ImageStamp.image(of: annotation)?.turned(annotation.rotation) else { return nil }
        self.annotation = styled
        self.image = image
        crop = ImageCrop(annotation.bounds, on: page, index: index, editor: editor)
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

    func key(_ event: NSEvent, editor: DocumentEditor) -> Bool {
        crop.key(event, editor: editor)
    }

    func hides(_ annotation: PDFAnnotation) -> Bool {
        annotation === self.annotation
    }

    func deactivate(editor: DocumentEditor) {
        if crop.close(editor: editor) {
            _apply(editor: editor)
        }
        editor.redraw(page: crop.index)
    }

    func draw(on page: PDFPage, zoom: CGFloat, in context: CGContext) {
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
        let w = CGFloat(image.width) / frame.width, h = CGFloat(image.height) / frame.height
        let pixels = CGRect(
            x: (crop.minX - frame.minX) * w,
            y: (frame.maxY - crop.maxY) * h,
            width: crop.width * w,
            height: crop.height * h
        )
        return image.cropping(to: pixels.integral)
    }

    private func _apply(editor: DocumentEditor) {
        guard crop.changed else { return }
        let target = annotation
        let before = (art: target.art, bounds: target.bounds)
        var art = before.art
        if crop.trimmed, let piece = Self.cropped(image, frame: crop.image, crop: crop.area)?.turned(-target.rotation) {
            art = ImageSignature(image: piece)
        }
        let after = (art: art, bounds: crop.area)
        editor.perform(
            String(localized: "Crop Image"),
            on: crop.index,
            change: { _ in
                target.art = after.art
                target.bounds = after.bounds
            },
            revert: { _ in
                target.art = before.art
                target.bounds = before.bounds
            }
        )
    }

    private func _finish(editor: DocumentEditor) {
        editor.use(editor.pointer)
        editor.pointer.select(annotation, on: crop.index, editor: editor)
    }
}
