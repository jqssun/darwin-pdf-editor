import AppKit
import PDFKit

@MainActor
final class MarkupTool: AnnotatingTool {
    let kind: ToolKind
    private let settings: AnnotateSettings
    private var preview: [Markup.Change] = []

    init(_ kind: ToolKind, settings: AnnotateSettings) {
        self.kind = kind
        self.settings = settings
    }

    var button: AnnotateTool {
        switch kind {
        case .highlight: .highlight
        case .strikethrough: .strikethrough
        default: .underline
        }
    }

    var params: ToolKind? {
        kind
    }

    var cursor: NSCursor {
        .iBeam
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

    func previews(on page: PDFPage) -> [PDFAnnotation] {
        preview.filter { $0.page === page }.map(\.new)
    }

    func hides(_ annotation: PDFAnnotation) -> Bool {
        preview.contains { $0.old.contains { $0 === annotation } }
    }

    func deactivate(editor: DocumentEditor) {
        preview = []
        editor.selectTool.deactivate(editor: editor)
    }

    /// selection redraw covers same pages
    private func _plan(_ editor: DocumentEditor) {
        preview = editor.selectTool.selection.map { Markup.plan(kind, color: settings[kind].color, to: $0, author: settings.author) } ?? []
    }
}

@MainActor
enum Markup {
    struct Change {
        let page: PDFPage
        let old: [PDFAnnotation]
        let new: PDFAnnotation
    }

    static func apply(_ kind: ToolKind, color: RGBA, to selection: PDFSelection, editor: DocumentEditor, author: String) {
        commit(plan(kind, color: color, to: selection, author: author), kind, editor: editor)
    }

    static func plan(_ kind: ToolKind, color: RGBA, to selection: PDFSelection, author: String) -> [Change] {
        guard let subtype = kind.markup else { return [] }
        let type = String(subtype.rawValue.dropFirst())
        return selection.pages.compactMap { page in
            let rects = selection.lineRects(on: page).filter { !$0.isEmpty }
            guard !rects.isEmpty else { return nil }
            // other colors merge only when fully covered
            let old = page.annotations.filter {
                $0.type == type && Geometry.overlaps($0.quadRects, rects)
                    && ($0.stroke?.near(color) == true || Geometry.contained($0.quadRects, in: rects))
            }
            let annotation = StyledAnnotation(subtype, bounds: .zero, author: author)
            annotation.stroke = color
            annotation.setQuadRects(Geometry.merge(old.flatMap(\.quadRects) + rects))
            return Change(page: page, old: old, new: annotation)
        }
    }

    static func commit(_ changes: [Change], _ kind: ToolKind, editor: DocumentEditor) {
        guard !changes.isEmpty else { return }
        editor.group(kind.name) {
            for change in changes {
                editor.replace(change.old, with: [change.new], on: change.page, name: kind.name)
            }
        }
    }
}
