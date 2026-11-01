import PDFKit

enum Flattener {
    private static let live: Set<String> = ["Link", "Sound", "Text"]
    private static let markup: Set<String> = ["Highlight", "Underline", "StrikeOut", "Squiggly"]
    private static let noteSize: CGFloat = 20

    /// burn-in also burns links and notes
    static func flatten(_ data: Data) -> PDFDocument? {
        guard let source = PDFDocument(data: data) else { return nil }
        var kept: [[PDFAnnotation]] = []
        for index in 0 ..< source.pageCount {
            guard let page = source.page(at: index) else { return nil }
            let lifted = page.annotations.filter { live.contains($0.type ?? "") }
            let notes = page.annotations.filter { markup.contains($0.type ?? "") && $0.contents?.isEmpty == false }.map(_note)
            for annotation in page.annotations where lifted.contains(annotation) || annotation.type == "Popup" {
                page.removeAnnotation(annotation)
            }
            kept.append(lifted + notes)
        }
        guard let burned = source.dataRepresentation(options: [PDFDocumentWriteOption.burnInAnnotationsOption: true]),
              let output = PDFDocument(data: burned), output.pageCount == kept.count else { return nil }
        for (index, annotations) in kept.enumerated() {
            for annotation in annotations {
                output.page(at: index)?.addAnnotation(_recreate(annotation, from: source, in: output))
            }
        }
        return output
    }

    private static func _note(for markup: PDFAnnotation) -> PDFAnnotation {
        let frame = markup.bounds
        let note = PDFAnnotation(
            bounds: CGRect(x: frame.maxX, y: frame.maxY - noteSize, width: noteSize, height: noteSize),
            forType: .text,
            withProperties: nil
        )
        note.contents = markup.contents
        note.color = markup.color
        note.userName = markup.userName
        note.iconType = .comment
        return note
    }

    /// annotations moved between documents are dropped on write
    private static func _recreate(_ annotation: PDFAnnotation, from source: PDFDocument, in output: PDFDocument) -> PDFAnnotation {
        var properties = annotation.annotationKeyValues
        for key in ["/P", "/Popup", "/Parent"] {
            properties.removeValue(forKey: key)
        }
        let fresh = PDFAnnotation(
            bounds: annotation.bounds,
            forType: PDFAnnotationSubtype(rawValue: annotation.type ?? ""),
            withProperties: properties
        )
        if let destination = annotation.destination {
            fresh.destination = _move(destination, from: source, to: output)
        }
        if let action = annotation.action as? PDFActionGoTo {
            fresh.action = PDFActionGoTo(destination: _move(action.destination, from: source, to: output))
        }
        return fresh
    }

    private static func _move(_ destination: PDFDestination, from source: PDFDocument, to output: PDFDocument) -> PDFDestination {
        guard let page = destination.page, let target = output.page(at: source.index(for: page)) else { return destination }
        let moved = PDFDestination(page: target, at: destination.point)
        moved.zoom = destination.zoom
        return moved
    }
}
