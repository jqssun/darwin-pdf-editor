import PDFKit

@MainActor
enum ContextMenu {
    static func annotations(_ annots: [Annot], editor: DocumentEditor) -> [MenuNode] {
        guard let annot = annots.first else { return [] }
        if annot.isWidget {
            let delete = MenuNode.action(String(localized: "Delete"), enabled: !annots.contains(where: \.isFrozen)) {
                editor.pointer.delete(editor: editor)
            }
            return (annots.count == 1 ? _properties(editor) : []) + [delete]
        }
        guard annots.count == 1 else {
            return _clipboard(annots, editor: editor)
                + (Arrange.canRotate(annots) ? [Arrange.rotateItem(annots, editor: editor)] : [])
                + (Arrange.canAlign(annots) ? [Arrange.alignItem(annots, editor: editor)] : [])
        }
        guard !annot.isSignature else { return _clipboard(annots, editor: editor) }
        let items = _items(annot, editor: editor)
        return items.isEmpty ? [] : _properties(editor) + Arrange.orderItems(annot, editor: editor) + [.divider] + items
    }

    private static func _properties(_ editor: DocumentEditor) -> [MenuNode] {
        guard let model = editor.model, model.compact else { return [] }
        return [.action(String(localized: "Properties…")) { model.showOptions.send(true) }, .divider]
    }

    static func text(_ selection: PDFSelection, editor: DocumentEditor) -> [MenuNode] {
        [.action(String(localized: "Copy")) { editor.selectTool.copy() }, .divider] + marks(selection, editor: editor)
    }

    static func marks(_ selection: PDFSelection, editor: DocumentEditor) -> [MenuNode] {
        let settings = AnnotationsSettings.shared
        let marks: [ToolKind] = [.highlight, .underline, .squiggly, .strikethrough]
        return [
            .action(ToolKind.note.name) {
                let changes = Markup.plan(.highlight, params: settings[.highlight], to: selection, editor: editor, author: settings.author)
                Markup.commit(changes, .highlight, editor: editor)
                if let added = changes.first?.new { editor.pointer.note(added, editor: editor) }
            }
        ] + marks.map { kind in
            .action(kind.name) { Markup.apply(kind, params: settings[kind], to: selection, editor: editor, author: settings.author) }
        }
    }

    static func page(_ hit: PageHit, editor: DocumentEditor) -> [MenuNode] {
        guard editor.mode != .forms else { return [] }
        let paste: [MenuNode] = AnnotationClipboard.canPaste() ? [
            .action(String(localized: "Paste")) { AnnotationClipboard.paste(at: hit.point, on: hit.page, editor: editor) },
            .divider
        ] : []
        return paste + [
            .action(ToolKind.note.name) { editor.pointer.note(at: hit, editor: editor) },
            .action(ToolKind.text.name) { editor.pointer.type(at: hit, editor: editor) }
        ]
    }

    private static func _items(_ annot: Annot, editor: DocumentEditor) -> [MenuNode] {
        let basic = _clipboard([annot], editor: editor)
        switch annot.subtype {
        case "Ink", "Square", "Circle", "PolyLine", "Polygon":
            return basic
        case "FreeText":
            return basic + [Arrange.rotateItem([annot], editor: editor)]
        case "Stamp":
            return (ImageStamp.isImage(annot) ? [_save(annot, editor: editor)] : []) + basic + [Arrange.rotateItem([annot], editor: editor)]
        case "Line":
            let ends = annot.endings
            guard ends.start != ends.end else { return basic }
            return basic + [.divider, .action(String(localized: "Flip Arrow")) {
                Properties.change(annot, editor: editor, name: String(localized: "Flip Arrow")) { $0.endings = (ends.end, ends.start) }
            }]
        case "Highlight", "Underline", "Squiggly", "StrikeOut":
            let marked = editor.markedText(annot)
            return [
                .action(ToolKind.note.name) { editor.pointer.note(annot, editor: editor) },
                .action(String(localized: "Copy"), enabled: marked != nil) { if let marked { Clipboard.general.write(marked) } },
                .divider,
                _delete([annot], editor: editor)
            ]
        default:
            return []
        }
    }

    private static func _clipboard(_ annots: [Annot], editor: DocumentEditor) -> [MenuNode] {
        (AnnotationClipboard.canCopy(annots) ? [.action(String(localized: "Copy")) { AnnotationClipboard.write(annots) }] : [])
            + [
                .action(String(localized: "Duplicate")) { editor.pointer.duplicate(editor: editor) },
                .divider,
                _delete(annots, editor: editor)
            ]
    }

    private static func _delete(_ annots: [Annot], editor: DocumentEditor) -> MenuNode {
        .action(String(localized: "Delete")) { editor.remove(annots, name: String(localized: "Delete")) }
    }

    private static func _save(_ annot: Annot, editor: DocumentEditor) -> MenuNode {
        .action(String(localized: "Save…")) {
            guard let image = ImageStamp.image(of: annot), let index = annot.page?.index else { return }
            image.save(page: index, editor: editor)
        }
    }
}
