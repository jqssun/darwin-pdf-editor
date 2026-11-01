import AppKit
import PDFKit

extension PDFAnnotationKey {
    static let signType = PDFAnnotationKey(rawValue: "/PDFEditorSignType")
}

@MainActor
enum SignaturePlacement {
    static func rect(for signature: any Signature, at point: CGPoint, on page: PDFPage) -> CGRect {
        let crop = page.bounds(for: .cropBox)
        let size = signature.size
        guard size.width > 0, size.height > 0 else { return CGRect(origin: point, size: .zero) }
        let k = min(signature.pdfScale / size.height, crop.width / size.width, crop.height / size.height)
        let box = CGSize(width: size.width * k, height: size.height * k)
        let x = min(max(point.x - box.width / 2, crop.minX), crop.maxX - box.width)
        let y = min(max(point.y - box.height / 2, crop.minY), crop.maxY - box.height)
        return CGRect(origin: CGPoint(x: x, y: y), size: box)
    }

    static func annotation(for signature: any Signature, in rect: CGRect, type: SignatureType) -> PDFAnnotation {
        let ink = signature as? InkSignature
        let annotation = StyledAnnotation(bounds: rect, forType: ink == nil ? .stamp : .ink, withProperties: nil)
        annotation.art = signature
        annotation.setValue(NSNumber(value: type.rawValue), forAnnotationKey: .signType)
        guard let ink else { return annotation }
        let transform = ink.fit(in: rect)
        let border = PDFBorder()
        border.lineWidth = ink.width * transform.a
        annotation.border = border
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

    static func place(_ signature: any Signature, type: SignatureType, at point: CGPoint, page index: Int, editor: DocumentEditor) {
        guard let page = editor.document.page(at: index) else { return }
        let added = annotation(for: signature, in: rect(for: signature, at: point, on: page), type: type)
        editor.perform(
            String(localized: "Add Signature"),
            on: index,
            change: { _ in page.addAnnotation(added) },
            revert: { _ in page.removeAnnotation(added) }
        )
    }

    static func place(_ signature: any Signature, type: SignatureType, into widget: PDFAnnotation, editor: DocumentEditor) {
        let fitted = CGRect(origin: .zero, size: signature.size).applying(signature.fit(in: widget.bounds.insetBy(dx: 2, dy: 2)))
        fill(widget, with: annotation(for: signature, in: fitted, type: type), editor: editor)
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
            annotation.value(forAnnotationKey: .signType) != nil && !DigitalSigning.isApplied(annotation) && widget.bounds.contains(CGPoint(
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
    let type: SignatureType

    init(_ signature: any Signature, type: SignatureType) {
        self.signature = signature
        self.type = type
    }

    var cursor: NSCursor {
        .crosshair
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        if let field = hit.page.annotations
            .last(where: { $0.fieldKind == .signature && !$0.isHiddenWidget && $0.bounds.contains(hit.point) })
        {
            SignaturePlacement.place(signature, type: type, into: field, editor: editor)
        } else {
            SignaturePlacement.place(signature, type: type, at: hit.point, page: hit.index, editor: editor)
        }
        editor.use(editor.pointer)
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {}

    func end(_ hit: PageHit, editor: DocumentEditor) {}
}
