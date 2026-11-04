import AppKit

@MainActor
enum AnnotationCommands {
    static var nodes: [MenuNode] {
        [.divider, .command(String(localized: "Remove All Annotations"), #selector(ReaderWindowController.removeAllAnnotations(_:)))]
    }

    private static let _removable: Set = [
        "Stamp", "Caret", "FileAttachment", "FreeText", "Ink", "Line", "Text", "PolyLine",
        "Square", "Circle", "Polygon", "Sound", "Highlight", "Underline", "StrikeOut", "Squiggly"
    ]

    static func removeAll(editor: DocumentEditor) {
        var doomed: Set<Annot> = []
        for page in editor.doc.pages {
            for annot in page.annots where _removes(annot) {
                _collect(annot, into: &doomed)
            }
        }
        editor.remove(Array(doomed), name: "")
    }

    private static func _removes(_ annot: Annot) -> Bool {
        guard annot.flags.isDisjoint(with: [.hidden, .noView]), !annot.isSignature, _removable.contains(annot.subtype) else { return false }
        switch annot.subtype {
        case "FreeText": return annot.intent == "FreeTextCallout" || annot.attributedText.length > 0
        case "Text": return annot.dict["IRT"] == nil || annot.value("RT").name == "Group"
        default: return true
        }
    }

    private static func _collect(_ annot: Annot, into doomed: inout Set<Annot>) {
        guard let page = annot.page, doomed.insert(annot).inserted else { return }
        if ["Caret", "StrikeOut"].contains(annot.subtype), let other = _counterpart(annot, on: page) {
            _collect(other, into: &doomed)
        }
        for reply in page.annots where reply.subtype == "Text" && reply.dict["IRT"]?.ref == annot.num {
            _collect(reply, into: &doomed)
        }
    }

    private static func _counterpart(_ annot: Annot, on page: Page) -> Annot? {
        if let target = annot.dict["IRT"]?.ref { return Annot(num: target, doc: annot.doc) }
        guard annot.intent == "Replace" else { return nil }
        return page.annots.first { $0.dict["IRT"]?.ref == annot.num }
    }
}

extension ReaderWindowController {
    @objc func removeAllAnnotations(_ sender: Any?) {
        if let editor = model.editor { AnnotationCommands.removeAll(editor: editor) }
    }
}
