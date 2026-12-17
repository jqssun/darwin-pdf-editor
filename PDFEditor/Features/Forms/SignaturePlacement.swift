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
        let annot = AnnotationArt.stamp(signature, rect: rect, icon: "Signature", in: doc, author: AnnotationsSettings.shared.author)
        annot?.isSignature = true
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
        added.widget = widget
        let name = String(localized: "Add Signature")
        editor.perform(name) {
            editor.replace(signatures(in: widget), with: [added], on: page, name: name)
            widget.field.locked.forEach { $0.flags.insert(.readOnly) }
        }
    }

    static func clear(_ widget: Annot, editor: DocumentEditor) {
        let removed = signatures(in: widget)
        guard !removed.isEmpty else { return }
        let name = String(localized: "Clear")
        editor.perform(name) {
            editor.remove(removed, name: name)
            widget.field.locked.forEach { $0.flags.remove(.readOnly) }
        }
    }

    static func signatures(in widget: Annot) -> [Annot] {
        widget.page?.annots.filter { $0.isSignature && $0.widget == widget } ?? []
    }
}
