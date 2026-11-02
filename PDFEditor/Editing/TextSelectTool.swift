import AppKit
import PDFKit

@MainActor
final class TextSelectTool: PageTool {
    private(set) var selection: PDFSelection?
    private var anchor: PageHit?

    var cursor: NSCursor {
        .iBeam
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        anchor = hit
        switch hit.event.clickCount {
        case 2:
            _select(hit.page.selectionForWord(at: hit.point), editor: editor)
        case 3:
            _select(hit.page.selectionForLine(at: hit.point), editor: editor)
        default:
            _select(nil, editor: editor)
        }
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {
        guard let anchor, anchor.event.clickCount < 2 else { return }
        _select(editor.document.selection(from: anchor.page, at: anchor.point, to: hit.page, at: hit.point), editor: editor)
    }

    func end(_ hit: PageHit, editor: DocumentEditor) {
        anchor = nil
    }

    func draw(on page: PDFPage, zoom: CGFloat, in context: CGContext) {
        guard let selection, selection.pages.contains(page) else { return }
        context.setFillColor(NSColor.selectedTextBackgroundColor.withAlphaComponent(0.5).cgColor)
        context.fill(selection.lineRects(on: page))
    }

    func deactivate(editor: DocumentEditor) {
        _select(nil, editor: editor)
    }

    private func _select(_ next: PDFSelection?, editor: DocumentEditor) {
        let touched = (selection?.pages ?? []) + (next?.pages ?? [])
        selection = next.flatMap { $0.string?.isEmpty == false ? $0 : nil }
        for page in touched {
            editor.redraw(page: editor.document.index(for: page))
        }
    }
}

extension PDFSelection {
    func lineRects(on page: PDFPage) -> [CGRect] {
        selectionsByLine().filter { $0.pages.contains(page) }.map { $0.bounds(for: page) }
    }

    func lineRects(in document: PDFDocument) -> [Int: [CGRect]] {
        pages.reduce(into: [:]) { out, page in out[document.index(for: page), default: []] += lineRects(on: page) }
    }
}
