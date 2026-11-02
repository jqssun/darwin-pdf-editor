import AppKit

extension NSPasteboard.PasteboardType {
    static let annotations = Self("app.mlop.pdfeditor.annotations")
}

@MainActor
enum AnnotationClipboard {
    private static let _copyable: Set = ["Square", "Circle", "Line", "PolyLine", "Polygon", "FreeText", "Ink", "Stamp"]

    static func canCopy(_ annots: [Annot]) -> Bool {
        !annots.isEmpty && annots.allSatisfy { _copyable.contains($0.subtype) }
    }

    static func canPaste(_ pasteboard: NSPasteboard = .general) -> Bool {
        pasteboard.availableType(from: [.annotations]) != nil
    }

    static func write(_ annots: [Annot], to pasteboard: NSPasteboard = .general) {
        guard let page = annots.first?.page else { return }
        let target = PDFStore.blank()
        var map: [Int: Int] = [:]
        let copied = annots.map { target.copy($0.ref, from: $0.store, map: &map, skip: ["P", "IRT", "StructParent"]) }
        let clip = target.add(.dict(["Type": .name("Page"), "MediaBox": .rect(page.cropBox), "Annots": .array(copied)]))
        Doc(store: target).insert([clip], at: 0)
        pasteboard.clearContents()
        pasteboard.setData(target.rewritten(.none), forType: .annotations)
    }

    static func paste(from pasteboard: NSPasteboard = .general, at point: CGPoint, on page: Page, editor: DocumentEditor) {
        guard let data = pasteboard.data(forType: .annotations), let source = try? PDFStore(data: data),
              let clip = Doc(store: source).page(at: 0) else { return }
        var map: [Int: Int] = [:]
        let pasted = clip.annots.compactMap { annot in
            editor.store.copy(annot.ref, from: source, map: &map).ref.map { Annot(num: $0, doc: editor.doc) }
        }
        guard !pasted.isEmpty else { return }
        let frame = pasted.reduce(CGRect.null) { $0.union($1.rect) }
        let placed = frame.offsetBy(dx: point.x - frame.midX, dy: point.y - frame.midY).clamped(in: page.cropBox)
        for annot in pasted {
            annot["NM"] = .text(UUID().uuidString)
            let shape = AnnotationShape(annot)
            shape.apply(to: annot, bounds: shape.bounds.offsetBy(dx: placed.minX - frame.minX, dy: placed.minY - frame.minY))
        }
        editor.add(pasted, to: page, name: String(localized: "Paste"))
        editor.select(pasted)
    }
}
