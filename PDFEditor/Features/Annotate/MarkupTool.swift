import AppKit
import PDFKit

@MainActor
final class MarkupTool: AnnotatingTool {
    let kind: ToolKind
    private let settings: AnnotateSettings
    private weak var text: TextSelectTool?

    init(_ kind: ToolKind, settings: AnnotateSettings) {
        self.kind = kind
        self.settings = settings
    }

    var button: AnnotateTool {
        switch kind {
        case .highlight: .highlight
        case .strikeout: .strikeout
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
        text = editor.selectTool
        editor.selectTool.begin(hit, editor: editor)
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {
        editor.selectTool.drag(hit, editor: editor)
    }

    func end(_ hit: PageHit, editor: DocumentEditor) {
        editor.selectTool.end(hit, editor: editor)
        guard let selection = editor.selectTool.selection else { return }
        Markup.apply(kind, color: settings[kind].color, to: selection, editor: editor, author: settings.author)
        editor.selectTool.deactivate(editor: editor)
    }

    func draw(on page: PDFPage, zoom: CGFloat, in context: CGContext) {
        text?.draw(on: page, zoom: zoom, in: context)
    }

    func deactivate(editor: DocumentEditor) {
        editor.selectTool.deactivate(editor: editor)
    }
}

@MainActor
enum Markup {
    @discardableResult
    static func apply(
        _ kind: ToolKind,
        color: RGBA,
        to selection: PDFSelection,
        editor: DocumentEditor,
        author: String
    ) -> [PDFAnnotation] {
        guard let subtype = kind.markup else { return [] }
        let type = String(subtype.rawValue.dropFirst())
        let lines = selection.selectionsByLine()
        var created: [PDFAnnotation] = []
        editor.undoManager.beginUndoGrouping()
        defer { editor.undoManager.endUndoGrouping() }
        for page in selection.pages {
            let rects = lines.filter { $0.pages.contains(page) }.map { $0.bounds(for: page) }.filter { !$0.isEmpty }
            guard !rects.isEmpty else { continue }
            // other colors merge only when fully covered
            let old = page.annotations.filter {
                $0.type == type && Geometry.overlaps($0.quadRects, rects)
                    && ($0.stroke?.near(color) == true || Geometry.contained($0.quadRects, in: rects))
            }
            let annotation = StyledAnnotation(subtype, bounds: .zero, author: author)
            annotation.stroke = color
            annotation.setQuadRects(Geometry.merge(old.flatMap(\.quadRects) + rects))
            editor.perform(kind.name, on: editor.document.index(for: page), change: { _ in
                old.forEach(page.removeAnnotation)
                page.addAnnotation(annotation)
            }, revert: { _ in
                page.removeAnnotation(annotation)
                old.forEach(page.addAnnotation)
            })
            created.append(annotation)
        }
        return created
    }
}
