import PDFKit

@MainActor
final class MarkupTool: AnnotatingTool {
    let kind: ToolKind
    let settings: AnnotationsSettings
    private var preview: [Markup.Change] = []

    init(_ kind: ToolKind, settings: AnnotationsSettings) {
        self.kind = kind
        self.settings = settings
    }

    var button: AnnotationsTool {
        switch kind {
        case .highlight: .highlight
        case .strikethrough: .strikethrough
        default: .underline
        }
    }

    var params: ToolKind? {
        kind
    }

    var cursor: Cursor {
        .iBeam
    }

    var drawsTextSelection: Bool {
        true
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        editor.selectTool.begin(hit, editor: editor)
        _plan(editor)
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {
        editor.selectTool.drag(hit, editor: editor)
        _plan(editor)
    }

    func end(_ hit: PageHit, editor: DocumentEditor) {
        editor.selectTool.end(hit, editor: editor)
        Markup.commit(preview, kind, editor: editor)
        deactivate(editor: editor)
    }

    func previews(on page: Page) -> [Annot] {
        preview.filter { $0.page == page }.map(\.new)
    }

    func hides(_ annotation: Annot) -> Bool {
        preview.contains { $0.old.contains(annotation) }
    }

    func deactivate(editor: DocumentEditor) {
        preview = []
        editor.selectTool.deactivate(editor: editor)
    }

    private func _plan(_ editor: DocumentEditor) {
        preview = editor.selectTool.selection.map {
            Markup.plan(kind, params: settings[kind], to: $0, editor: editor, author: settings.author)
        } ?? []
    }
}

@MainActor
enum Markup {
    struct Change {
        let page: Page
        let old: [Annot]
        let new: Annot
    }

    static func apply(_ kind: ToolKind, params: ToolParams, to selection: PDFSelection, editor: DocumentEditor, author: String) {
        commit(plan(kind, params: params, to: selection, editor: editor, author: author), kind, editor: editor)
    }

    static func plan(_ kind: ToolKind, params: ToolParams, to selection: PDFSelection, editor: DocumentEditor, author: String) -> [Change] {
        guard let type = kind.markup else { return [] }
        return selection.indices.compactMap { index in
            let rects = selection.lineRects(at: index).filter { !$0.isEmpty }
            guard !rects.isEmpty, let page = editor.doc.page(at: index) else { return nil }
            let old = page.annots.filter {
                let quads = $0.quads.map(\.bounds)
                return $0.subtype == type && Geometry.overlaps(quads, rects)
                    && ($0.stroke?.near(params.color) == true && $0.blend == params.blend || Geometry.contained(quads, in: rects))
            }
            let merged = Geometry.merge(old.flatMap { $0.quads.map(\.bounds) } + rects)
            let annot = Annot.make(type, rect: merged.reduce(CGRect.null) { $0.union($1) }, in: editor.doc, author: author)
            annot.stroke = params.color
            annot.blend = params.blend
            let turn = selection.turn(at: index)
            annot.quads = merged.map { Quad($0, turn: turn) }
            return Change(page: page, old: old, new: annot)
        }
    }

    static func commit(_ changes: [Change], _ kind: ToolKind, editor: DocumentEditor) {
        guard !changes.isEmpty else { return }
        editor.perform(kind.name) {
            for change in changes {
                AnnotationArt.refresh(change.new)
                editor.replace(change.old, with: [change.new], on: change.page, name: kind.name)
            }
        }
    }
}
