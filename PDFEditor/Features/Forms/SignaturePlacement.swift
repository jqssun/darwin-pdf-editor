import AppKit
import PDFKit

extension PDFAnnotationKey {
    static let signature = PDFAnnotationKey(rawValue: "/PDFEditorSignature")
}

extension PDFAnnotation {
    var isSignature: Bool {
        get { value(forAnnotationKey: .signature) != nil }
        set {
            if newValue { setValue(true, forAnnotationKey: .signature) } else { removeValue(forAnnotationKey: .signature) }
        }
    }

    var slot: CGRect {
        bounds.insetBy(dx: 2, dy: 2)
    }
}

@MainActor
enum SignaturePlacement {
    static func rect(for signature: any Signature, at point: CGPoint, on page: PDFPage) -> CGRect {
        let crop = page.bounds(for: .cropBox)
        let size = signature.size
        guard size.width > 0, size.height > 0 else { return CGRect(origin: point, size: .zero) }
        let k = SignatureDefaults.pdfScale / size.height
        let box = CGSize(width: size.width * k, height: size.height * k)
        return CGRect(origin: CGPoint(x: point.x - box.width / 2, y: point.y - box.height / 2), size: box).clamped(in: crop)
    }

    static func annotation(for signature: any Signature, in rect: CGRect) -> PDFAnnotation {
        let ink = signature as? InkSignature
        let annotation = StyledAnnotation(ink == nil ? .stamp : .ink, bounds: rect, author: AnnotateSettings.shared.author)
        annotation.art = signature
        annotation.isSignature = true
        guard let ink else { return annotation }
        let transform = ink.fit(in: rect)
        annotation.border = PDFBorder(width: SignatureDefaults.width * transform.a, dash: [])
        annotation.color = ink.color
        for stroke in ink.paths {
            let path = NSBezierPath()
            for (index, point) in stroke.enumerated() {
                let local = point.point.applying(transform)
                let shifted = CGPoint(x: local.x - rect.minX, y: local.y - rect.minY)
                if index == 0 { path.move(to: shifted) } else { path.line(to: shifted) }
            }
            annotation.add(path)
        }
        return annotation
    }

    static func place(_ signature: any Signature, at point: CGPoint, page index: Int, editor: DocumentEditor) {
        guard let page = editor.document.page(at: index) else { return }
        let added = annotation(for: signature, in: rect(for: signature, at: point, on: page))
        editor.add([added], to: page, name: String(localized: "Add Signature"))
    }

    static func place(_ signature: any Signature, into widget: PDFAnnotation, editor: DocumentEditor) {
        let fitted = signature.size.fitted(in: widget.slot)
        fill(widget, with: annotation(for: signature, in: fitted), editor: editor)
    }

    static func fill(_ widget: PDFAnnotation, with added: PDFAnnotation, editor: DocumentEditor) {
        guard let page = widget.page, let field = FormField(widget, in: editor.document) else { return }
        let index = editor.document.index(for: page)
        let removed = signatures(in: widget)
        let locked = locks(for: field, in: editor.document).filter { !$0.isReadOnly }
        editor.perform(String(localized: "Add Signature"), on: index, change: { _ in
            removed.forEach(page.removeAnnotation)
            page.addAnnotation(added)
            locked.forEach { $0.isReadOnly = true }
        }, revert: { _ in
            page.removeAnnotation(added)
            removed.forEach(page.addAnnotation)
            locked.forEach { $0.isReadOnly = false }
        })
    }

    static func clear(_ widget: PDFAnnotation, editor: DocumentEditor) {
        guard let page = widget.page, let field = FormField(widget, in: editor.document) else { return }
        let removed = signatures(in: widget)
        guard !removed.isEmpty else { return }
        let locked = locks(for: field, in: editor.document).filter(\.isReadOnly)
        editor.perform(String(localized: "Clear"), on: editor.document.index(for: page), change: { _ in
            removed.forEach(page.removeAnnotation)
            locked.forEach { $0.isReadOnly = false }
        }, revert: { _ in
            removed.forEach(page.addAnnotation)
            locked.forEach { $0.isReadOnly = true }
        })
    }

    static func signatures(in widget: PDFAnnotation) -> [PDFAnnotation] {
        guard let page = widget.page else { return [] }
        return page.annotations.filter { annotation in
            annotation.isSignature && !DigitalSigning.isApplied(annotation) && widget.bounds.contains(CGPoint(
                x: annotation.bounds.midX,
                y: annotation.bounds.midY
            ))
        }
    }

    static func locks(for field: FormField, in document: PDFDocument) -> [PDFAnnotation] {
        let fields = FormField.all(in: document)
        let names = FormTree(document: document).locked(by: field, among: fields.map(\.name))
        return fields.filter { names.contains($0.name) }.flatMap(\.widgets)
    }
}

@MainActor
final class SignatureTool: PageTool {
    let signature: any Signature

    init(_ signature: any Signature) {
        self.signature = signature
    }

    var cursor: NSCursor {
        .crosshair
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        if let field = hit.page.annotations
            .last(where: { $0.fieldKind == .signature && !$0.isHiddenWidget && $0.bounds.contains(hit.point) })
        {
            SignaturePlacement.place(signature, into: field, editor: editor)
        } else {
            SignaturePlacement.place(signature, at: hit.point, page: hit.index, editor: editor)
        }
        editor.use(editor.pointer)
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {}

    func end(_ hit: PageHit, editor: DocumentEditor) {}
}
