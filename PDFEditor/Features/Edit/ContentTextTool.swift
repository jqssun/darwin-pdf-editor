import AppKit
import PDFKit

/// hosted over entire page
final class EditCanvas: NSView {
    var onDetach: (() -> Void)?

    override var isFlipped: Bool {
        true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let view = super.hitTest(point)
        return view === self ? nil : view
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { onDetach?() }
    }

    override func setFrameSize(_ size: NSSize) {
        let changed = size != frame.size && !subviews.isEmpty
        super.setFrameSize(size)
        if changed { onDetach?() }
    }
}

@MainActor
final class ContentTextTool: NSObject, PageTool, NSTextViewDelegate {
    private struct Editing {
        let index: Int
        let page: PDFPage
        let content: PageContent
        let block: ContentTextBlock?
        let left: CGFloat
        var top: CGFloat
        let width: CGFloat?
        let angle: CGFloat
        let zoom: CGFloat
        let view: NSTextView
        let canvas: EditCanvas
        let undo: UndoManager
    }

    unowned let session: EditSession
    private var editing: Editing?
    private var dirty = false
    private var drag: (index: Int, start: CGPoint, end: CGPoint)?

    init(session: EditSession) {
        self.session = session
    }

    var cursor: NSCursor {
        .iBeam
    }

    var isEditing: Bool {
        editing != nil
    }

    var textView: NSTextView? {
        editing?.view
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        if editing != nil {
            commit()
            return
        }
        let upright = CGFloat(hit.page.rotation) * .pi / 180
        let blocks = session.blocks(of: hit.page).filter { abs(remainder($0.angle - upright, 2 * .pi)) < 0.01 }
        if let block = blocks.first(where: { $0.contains(hit.point) }) {
            let target = hit.event.modifierFlags.contains(.option) ? block.line(at: hit.point) ?? block : block
            _start(target, hit: hit, at: hit.point, width: target.frame.width + 2, angle: target.angle)
            return
        }
        drag = (hit.index, hit.point, hit.point)
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {
        guard let drag, drag.index == hit.index else { return }
        self.drag?.end = hit.point
        editor.redraw(page: hit.index)
    }

    func end(_ hit: PageHit, editor: DocumentEditor) {
        guard let drag else { return }
        self.drag = nil
        editor.redraw(page: drag.index)
        let angle = CGFloat(hit.page.rotation) * .pi / 180
        let back = CGAffineTransform(rotationAngle: -angle)
        let rect = CGRect(corners: drag.start.applying(back), drag.end.applying(back))
        let corner = CGPoint(x: rect.minX, y: rect.maxY).applying(back.inverted())
        _start(nil, hit: hit, at: corner, width: rect.width > 8 ? rect.width : nil, angle: angle)
    }

    func deactivate(editor: DocumentEditor) {
        commit()
        drag = nil
    }

    func draw(on page: PDFPage, zoom: CGFloat, in context: CGContext) {
        if let drag, session.editor.document.index(for: page) == drag.index {
            EditSession.outline([CGRect(corners: drag.start, drag.end)], zoom: zoom, in: context)
        }
        guard let editing, editing.page === page, let block = editing.block else { return }
        context.setFillColor(NSColor.white.cgColor)
        for glyph in block.glyphs {
            context.addLines(between: glyph.quad)
            context.closePath()
        }
        context.setStrokeColor(NSColor.white.cgColor)
        context.setLineWidth(1)
        context.drawPath(using: .fillStroke)
    }

    func commit() {
        guard let editing else { return }
        self.editing = nil
        let text = Self.scaled(editing.view.textStorage ?? NSTextStorage(), by: 1 / editing.zoom)
        session.editor.host?.unhost(editing.canvas)
        session.typing = ContentTextStyle.stored
        session.editor.redraw(page: editing.index)
        session.changed()
        let empty = text.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard dirty, editing.block != nil || !empty else { return }
        let data = try? ContentEditing.text(
            text,
            replacing: editing.block,
            in: editing.content,
            left: editing.left,
            top: editing.top,
            width: editing.width,
            angle: editing.angle
        )
        session.commit(data, on: editing.index, name: editing.block == nil ? String(localized: "Add Text") : String(localized: "Edit Text"))
    }

    func apply(_ change: ContentTextChange) {
        guard let editing, let storage = editing.view.textStorage else { return }
        let view = editing.view
        var range = view.selectedRange()
        if range.length == 0 || { if case .alignment = change { true } else { false } }() {
            range = NSRange(location: 0, length: storage.length)
        }
        storage.beginEditing()
        switch change {
        case let .color(color):
            storage.addAttribute(.foregroundColor, value: color, range: range)
            view.typingAttributes[.foregroundColor] = color
        case let .alignment(alignment):
            storage.enumerateAttribute(.paragraphStyle, in: range) { value, part, _ in
                guard let style = ((value as? NSParagraphStyle) ?? .default).mutableCopy() as? NSMutableParagraphStyle else { return }
                style.alignment = alignment
                storage.addAttribute(.paragraphStyle, value: style, range: part)
            }
        default:
            storage.enumerateAttribute(.font, in: range) { value, part, _ in
                guard let font = value as? NSFont else { return }
                storage.addAttribute(.font, value: change.apply(to: font, scale: editing.zoom), range: part)
            }
            if let font = view.typingAttributes[.font] as? NSFont { view.typingAttributes[.font] = change.apply(
                to: font,
                scale: editing.zoom
            ) }
        }
        storage.endEditing()
        dirty = true
        _layout()
        textViewDidChangeSelection(Notification(name: NSTextView.didChangeSelectionNotification, object: view))
    }

    func textDidChange(_ notification: Notification) {
        dirty = true
        _layout()
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        guard let editing else { return }
        let view = editing.view
        let storage = view.textStorage ?? NSTextStorage()
        let location = min(view.selectedRange().location, max(0, storage.length - 1))
        let attributes = storage.length > 0 ? storage.attributes(at: location, effectiveRange: nil) : view.typingAttributes
        guard let font = attributes[.font] as? NSFont else { return }
        session.typing = ContentTextStyle(
            font: font.withSize(font.pointSize / editing.zoom),
            color: attributes[.foregroundColor] as? NSColor ?? .black,
            alignment: (attributes[.paragraphStyle] as? NSParagraphStyle)?.alignment ?? .left
        )
    }

    func textView(_ view: NSTextView, shouldChangeTextIn range: NSRange, replacementString text: String?) -> Bool {
        guard let text, !text.isEmpty, let font = view.typingAttributes[.font] as? NSFont,
              !FontResolver.canDisplay(text, with: font) else { return true }
        let named = FontResolver.font(named: font.fontName, size: font.pointSize)
        if let substitute = named.flatMap({ FontResolver.canDisplay(text, with: $0) ? $0 : nil }) ?? NSFont(
            name: EditSettings.defaultFontName,
            size: font.pointSize
        ) {
            view.typingAttributes[.font] = substitute
        }
        return true
    }

    func textView(_ view: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.cancelOperation(_:)) else { return false }
        commit()
        return true
    }

    func undoManager(for view: NSTextView) -> UndoManager? {
        editing?.undo
    }

    static func scaled(_ text: NSAttributedString, by factor: CGFloat) -> NSAttributedString {
        let out = NSMutableAttributedString(attributedString: text)
        let whole = NSRange(location: 0, length: out.length)
        out.enumerateAttribute(.font, in: whole) { value, range, _ in
            if let font = value as? NSFont { out.addAttribute(.font, value: font.withSize(font.pointSize * factor), range: range) }
        }
        out.enumerateAttribute(.paragraphStyle, in: whole) { value, range, _ in
            guard let style = (value as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle else { return }
            style.minimumLineHeight *= factor
            style.maximumLineHeight *= factor
            style.firstLineHeadIndent *= factor
            style.headIndent *= factor
            style.lineSpacing *= factor
            out.addAttribute(.paragraphStyle, value: style, range: range)
        }
        out.enumerateAttribute(.kern, in: whole) { value, range, _ in
            if let kern = value as? CGFloat { out.addAttribute(.kern, value: kern * factor, range: range) }
        }
        return out
    }

    private func _start(_ block: ContentTextBlock?, hit: PageHit, at point: CGPoint, width: CGFloat?, angle: CGFloat) {
        guard let host = session.editor.host, let content = session.content(of: hit.page) else { return }
        let zoom = hit.zoom
        let canvas = EditCanvas()
        host.host(canvas, over: hit.page.bounds(for: .cropBox), page: hit.index)
        let view = NSTextView(usingTextLayoutManager: false)
        view.isRichText = true
        view.allowsUndo = true
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = false
        view.textContainer?.containerSize = CGSize(width: width.map { $0 * zoom } ?? 1e6, height: 1e6)
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        view.wantsLayer = true
        view.layer?.borderColor = NSColor.controlAccentColor.cgColor
        view.layer?.borderWidth = 1
        let typing = Self.scaled(NSAttributedString(string: " ", attributes: session.typing.attributes), by: zoom)
        view.typingAttributes = typing.attributes(at: 0, effectiveRange: nil)
        if let block { view.textStorage?.setAttributedString(Self.scaled(block.attributed(), by: zoom)) }
        view.delegate = self
        let local = point.applying(CGAffineTransform(rotationAngle: -angle))
        editing = Editing(
            index: hit.index,
            page: hit.page,
            content: content,
            block: block,
            left: block?.frame.minX ?? local.x,
            top: local.y,
            width: width,
            angle: angle,
            zoom: zoom,
            view: view,
            canvas: canvas,
            undo: UndoManager()
        )
        dirty = false
        if let block, let first = block.lines.first { editing?.top = first.baseline + _baseline(view) / zoom }
        canvas.addSubview(view)
        canvas.onDetach = { [weak self] in self?.commit() }
        _layout()
        view.window?.makeFirstResponder(view)
        let click = PageGeometry(page: hit.page, zoom: zoom).viewPoint(hit.point)
        let index = block == nil ? 0 : view.characterIndexForInsertion(at: view.convert(click, from: canvas))
        view.setSelectedRange(NSRange(location: min(index, view.string.utf16.count), length: 0))
        textViewDidChangeSelection(Notification(name: NSTextView.didChangeSelectionNotification, object: view))
        session.editor.redraw(page: hit.index)
        session.changed()
    }

    private func _baseline(_ view: NSTextView) -> CGFloat {
        guard let manager = view.layoutManager, let container = view.textContainer else { return 0 }
        manager.ensureLayout(for: container)
        guard manager.numberOfGlyphs > 0 else { return (view.typingAttributes[.font] as? NSFont)?.ascender ?? 0 }
        return manager.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil).minY + manager.location(forGlyphAt: 0).y
    }

    private func _layout() {
        guard let editing, let manager = editing.view.layoutManager, let container = editing.view.textContainer else { return }
        manager.ensureLayout(for: container)
        let used = manager.usedRect(for: container).union(manager.extraLineFragmentRect)
        let size = CGSize(width: editing.width.map { $0 * editing.zoom } ?? max(used.width + 4, 8), height: max(used.height, 4))
        let reading = CGRect(
            x: editing.left,
            y: editing.top - size.height / editing.zoom,
            width: size.width / editing.zoom,
            height: size.height / editing.zoom
        )
        let page = reading.applying(CGAffineTransform(rotationAngle: editing.angle))
        let frame = PageGeometry(page: editing.page, zoom: editing.zoom).viewRect(page)
        editing.view.frame = CGRect(origin: frame.origin, size: size)
    }
}
