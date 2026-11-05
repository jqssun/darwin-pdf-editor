import Foundation

@MainActor
enum SignaturePlacement {
    static func rect(for signature: any Signature, at point: CGPoint, on page: Page) -> CGRect {
        let size = signature.size
        guard size.width > 0, size.height > 0 else { return CGRect(origin: point, size: .zero) }
        let k = SignatureDefaults.pdfScale / size.height
        let box = CGSize(width: size.width * k, height: size.height * k)
        return CGRect(origin: CGPoint(x: point.x - box.width / 2, y: point.y - box.height / 2), size: box).clamped(in: page.cropBox)
    }

    static func annotation(for signature: any Signature, in rect: CGRect, doc: Doc) -> Annot? {
        let image = signature is ImageSignature
        let annot = AnnotationArt.stamp(
            signature,
            rect: rect,
            icon: image ? nil : "Signature",
            in: doc,
            author: AnnotateSettings.shared.author
        )
        annot?.isSignature = true
        if image { annot?.intent = ImageStamp.intent }
        return annot
    }

    static func place(_ signature: any Signature, at point: CGPoint, page index: Int, editor: DocumentEditor) {
        guard let page = editor.doc.page(at: index),
              let added = annotation(for: signature, in: rect(for: signature, at: point, on: page), doc: editor.doc) else { return }
        editor.add([added], to: page, name: String(localized: "Add Signature"))
    }

    static func place(_ signature: any Signature, into widget: Annot, editor: DocumentEditor) {
        guard let added = annotation(for: signature, in: signature.size.fitted(in: widget.slot), doc: editor.doc) else { return }
        fill(widget, with: added, editor: editor)
    }

    static func fill(_ widget: Annot, with added: Annot, editor: DocumentEditor) {
        guard let page = widget.page else { return }
        let name = String(localized: "Add Signature")
        editor.fill(name) {
            editor.replace(signatures(in: widget), with: [added], on: page, name: name)
            widget.field.locked.forEach { $0.flags.insert(.readOnly) }
        }
    }

    static func clear(_ widget: Annot, editor: DocumentEditor) {
        let removed = signatures(in: widget)
        guard !removed.isEmpty else { return }
        let name = String(localized: "Clear")
        editor.fill(name) {
            editor.remove(removed, name: name)
            widget.field.locked.forEach { $0.flags.remove(.readOnly) }
        }
    }

    static func signatures(in widget: Annot) -> [Annot] {
        let bounds = widget.rect
        return widget.page?.annots.filter { $0.isSignature && bounds.contains(CGPoint(x: $0.rect.midX, y: $0.rect.midY)) } ?? []
    }
}

@MainActor
final class SignatureTool: PageTool {
    let signature: any Signature

    init(_ signature: any Signature) {
        self.signature = signature
    }

    var cursor: Cursor {
        .crosshair
    }

    func grabs(_ hit: PageHit, editor: DocumentEditor) -> Bool {
        false
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        if let widget = hit.page.annots
            .last(where: { $0.isWidget && $0.isVisible && $0.field.kind == .signature && $0.rect.contains(hit.point) })
        {
            SignaturePlacement.place(signature, into: widget, editor: editor)
        } else {
            SignaturePlacement.place(signature, at: hit.point, page: hit.index, editor: editor)
        }
        editor.use(editor.pointer)
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {}

    func end(_ hit: PageHit, editor: DocumentEditor) {}
}
