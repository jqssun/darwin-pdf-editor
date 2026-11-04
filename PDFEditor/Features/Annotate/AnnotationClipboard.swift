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
        let copied = annots.map { target.copy($0.ref, from: $0.store, map: &map, skip: _detached) }
        let clip = target.add(.dict(["Type": .name("Page"), "MediaBox": .rect(page.cropBox), "Annots": .array(copied)]))
        let doc = Doc(store: target)
        doc.insert([clip], at: 0)
        for (annot, copy) in zip(annots, copied) {
            copy.ref.map { AKExtras.rebase(Annot(num: $0, doc: doc), from: annot) }
        }
        pasteboard.clearContents()
        pasteboard.setData(target.rewritten(.none), forType: .annotations)
    }

    static func paste(from pasteboard: NSPasteboard = .general, at point: CGPoint, on page: Page, editor: DocumentEditor) {
        guard let data = pasteboard.data(forType: .annotations), let source = try? PDFStore(data: data),
              let clip = Doc(store: source).page(at: 0) else { return }
        let pasted = _clone(clip.annots, from: source, into: editor)
        guard !pasted.isEmpty else { return }
        let frame = pasted.reduce(CGRect.null) { $0.union($1.rect) }
        let placed = frame.offsetBy(dx: point.x - frame.midX, dy: point.y - frame.midY).clamped(in: page.cropBox)
        for annot in pasted {
            let shape = AnnotationShape(annot)
            shape.apply(to: annot, bounds: shape.bounds.offsetBy(dx: placed.minX - frame.minX, dy: placed.minY - frame.minY))
        }
        editor.add(pasted, to: page, name: String(localized: "Paste"))
        editor.select(pasted)
    }

    static func duplicate(_ annots: [Annot], nudge: CGFloat = 0, editor: DocumentEditor) -> [Annot] {
        guard let page = annots.first?.page else { return [] }
        let stack = page.annots
        let ordered = annots.sorted { (stack.firstIndex(of: $0) ?? 0) < (stack.firstIndex(of: $1) ?? 0) }
        let copies = _clone(ordered, from: editor.store, skip: _detached, into: editor)
        if nudge != 0 {
            let step = CGSize(width: nudge, height: nudge).applying(PageGeometry(page: page, zoom: 1).toView.inverted())
            for copy in copies {
                let shape = AnnotationShape(copy)
                let mid = CGPoint(x: shape.bounds.midX, y: shape.bounds.midY)
                let spot = CGPoint(x: mid.x + step.width, y: mid.y + step.height).clamped(in: page.cropBox)
                shape.apply(to: copy, bounds: shape.bounds.offsetBy(dx: spot.x - mid.x, dy: spot.y - mid.y))
            }
        }
        editor.add(copies, to: page, name: String(localized: "Duplicate"))
        return copies
    }

    private static let _detached: Set = ["P", "IRT", "StructParent"]

    private static func _clone(_ annots: [Annot], from source: PDFObjects, skip: Set<String> = [], into editor: DocumentEditor) -> [Annot] {
        var map: [Int: Int] = [:]
        return annots.compactMap { annot in
            let copy = editor.store.copy(annot.ref, from: source, map: &map, skip: skip).ref.map { Annot(num: $0, doc: editor.doc) }
            copy?["NM"] = .text(UUID().uuidString)
            copy.map { AKExtras.rebase($0, from: annot) }
            return copy
        }
    }
}
