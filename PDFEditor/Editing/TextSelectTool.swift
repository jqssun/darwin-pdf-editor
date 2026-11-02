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
        let page = editor.textPage(at: hit.index)
        switch hit.event.clickCount {
        case 2:
            _select(page?.selectionForWord(at: hit.point), editor: editor)
        case 3:
            _select(page?.selectionForLine(at: hit.point), editor: editor)
        default:
            _select(nil, editor: editor)
        }
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {
        guard let anchor, anchor.event.clickCount < 2, let from = editor.textPage(at: anchor.index),
              let to = editor.textPage(at: hit.index) else { return }
        _select(editor.text.selection(from: from, at: anchor.point, to: to, at: hit.point), editor: editor)
    }

    func end(_ hit: PageHit, editor: DocumentEditor) {
        anchor = nil
    }

    func draw(on page: Page, zoom: CGFloat, in context: CGContext) {
        guard let selection, let index = page.index else { return }
        context.setFillColor(NSColor.selectedTextBackgroundColor.withAlphaComponent(0.5).cgColor)
        context.fill(selection.lineRects(at: index))
    }

    func deactivate(editor: DocumentEditor) {
        _select(nil, editor: editor)
    }

    func contains(_ hit: PageHit) -> Bool {
        selection?.lineRects(at: hit.index).contains { $0.contains(hit.point) } == true
    }

    func selectWord(_ hit: PageHit, editor: DocumentEditor) {
        _select(editor.textPage(at: hit.index)?.selectionForWord(at: hit.point), editor: editor)
    }

    func copy() {
        if let text = selection?.string { NSPasteboard.general.write(text) }
    }

    private func _select(_ next: PDFSelection?, editor: DocumentEditor) {
        let touched = Set((selection?.indices ?? []) + (next?.indices ?? []))
        selection = next.flatMap { $0.string?.isEmpty == false ? $0 : nil }
        touched.forEach(editor.redraw(page:))
    }
}

extension NSPasteboard {
    func write(_ string: String) {
        clearContents()
        setString(string, forType: .string)
    }
}

extension PDFSelection {
    var indices: [Int] {
        pages.compactMap { page in page.document?.index(for: page) }
    }

    func lineRects(at index: Int) -> [CGRect] {
        selectionsByLine().flatMap { line in
            line.pages.filter { $0.document?.index(for: $0) == index }.map { line.bounds(for: $0) }
        }
    }

    var lineRects: [Int: [CGRect]] {
        Dictionary(indices.map { ($0, lineRects(at: $0)) }) { first, _ in first }
    }
}
