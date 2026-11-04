import AppKit
import PDFKit

@MainActor
final class TextSelectTool: PageTool {
    private enum Unit {
        case character, word, line, box
    }

    private(set) var selection: PDFSelection?
    private var anchor: (index: Int, point: CGPoint)?
    private var unit = Unit.character
    private var base: PDFSelection?
    private lazy var box = MarqueeBox()

    var cursor: NSCursor {
        .iBeam
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        anchor = (hit.index, hit.point)
        base = nil
        unit = .character
        if hit.event.modifierFlags.contains(.option) {
            unit = .box
        } else if hit.event.clickCount == 2 {
            unit = .word
        } else if hit.event.clickCount == 3 {
            unit = .line
        } else if hit.event.modifierFlags.contains(.shift), let selection, let start = selection.start {
            anchor = start
            base = selection
        }
        _track(hit, editor: editor)
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {
        _track(hit, editor: editor)
        guard unit == .box, let anchor, let rect = _box(hit, editor: editor) else { return }
        editor.host?.host(box, over: rect, page: anchor.index)
    }

    func end(_ hit: PageHit, editor: DocumentEditor) {
        anchor = nil
        base = nil
        editor.host?.unhost(box)
    }

    func drawMarks(on page: Page, zoom: CGFloat, active: Bool, in context: CGContext) {
        guard let selection, let index = page.index else { return }
        context.setFillColor((active ? NSColor.selectedTextBackgroundColor : .unemphasizedSelectedTextBackgroundColor).light)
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

    func selectAll(editor: DocumentEditor) {
        _select(editor.text.selectionForEntireDocument, editor: editor)
    }

    func copy() {
        if let text = selection?.string { NSPasteboard.general.write(text) }
    }

    private func _track(_ hit: PageHit, editor: DocumentEditor) {
        guard let anchor, let from = editor.textPage(at: anchor.index) else { return }
        if unit == .box {
            _select(_box(hit, editor: editor).flatMap(from.selection(for:)), editor: editor)
        } else if let to = editor.textPage(at: hit.index) {
            let range = _range(from: from, at: anchor.point, to: to, at: hit.point, in: editor.text)
            let found = [range, base].compactMap(\.self)
            found.dropFirst().forEach { found[0].add($0) }
            _select(found.first, editor: editor)
        }
    }

    private func _box(_ hit: PageHit, editor: DocumentEditor) -> CGRect? {
        guard let anchor else { return nil }
        return CGRect(corners: anchor.point, editor.host?.point(of: hit.event, on: anchor.index) ?? hit.point)
    }

    private func _range(from: PDFPage, at start: CGPoint, to: PDFPage, at end: CGPoint, in document: PDFDocument) -> PDFSelection? {
        if #available(macOS 15, *) {
            let granularity: PDFSelectionGranularity = switch unit {
            case .word: .word
            case .line: .line
            case .character, .box: .character
            }
            return document.selection(from: from, at: start, to: to, at: end, with: granularity)
        }
        var parts = [document.selection(from: from, at: start, to: to, at: end)]
        switch unit {
        case .word: parts += [from.selectionForWord(at: start), to.selectionForWord(at: end)]
        case .line: parts += [from.selectionForLine(at: start), to.selectionForLine(at: end)]
        case .character, .box: break
        }
        let found = parts.compactMap(\.self)
        found.dropFirst().forEach { found[0].add($0) }
        return found.first
    }

    private func _select(_ next: PDFSelection?, editor: DocumentEditor) {
        let touched = Set((selection?.indices ?? []) + (next?.indices ?? []))
        selection = next.flatMap { $0.string?.isEmpty == false ? $0 : nil }
        touched.forEach(editor.redraw(page:))
    }
}

extension NSColor {
    var light: CGColor {
        var color = cgColor
        NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance { color = cgColor }
        return color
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

    var start: (index: Int, point: CGPoint)? {
        guard let page = pages.first, let index = page.document?.index(for: page),
              let bounds = selectionsByLine().first?.bounds(for: page) else { return nil }
        return (index, CGPoint(x: bounds.midX, y: bounds.midY))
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

final class MarqueeBox: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.borderColor = NSColor.black.cgColor
        layer?.borderWidth = 1.5
        layer?.cornerRadius = 1.5
        layer?.zPosition = 800
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}
