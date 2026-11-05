#if os(macOS)
import AppKit
#else
import UIKit
#endif

@MainActor
final class ContentTextTool: NSObject, PageTool {
    private enum Gesture {
        case add(index: Int, start: CGPoint, end: CGPoint, snap: FrameSnap?)
        case frame(FrameDrag, limit: CGFloat, snap: FrameSnap?, before: TextPlacement)
        case turn(from: CGFloat, before: TextPlacement)
    }

    private struct Hover: Equatable {
        let index: Int
        let frame: CGRect
        let angle: CGFloat
    }

    unowned let session: EditSession
    private var editing: ContentTextBox?
    private var cover: PageCover?
    private var dirty = false
    private var gesture: Gesture?
    private var hovered: Hover?
    private var guides: (index: Int, lines: [(CGPoint, CGPoint)])?

    init(session: EditSession) {
        self.session = session
    }

    var cursor: Cursor {
        .iBeam
    }

    var creates: Bool {
        false
    }

    var undo: UndoManager? {
        editing?.undo
    }

    var isEditing: Bool {
        editing != nil
    }

    var isVertical: Bool {
        editing?.place.vertical ?? false
    }

    func hover(_ hit: PageHit?, editor: DocumentEditor) -> Cursor? {
        if let gesture { return _cursor(for: gesture) }
        _highlight(hit)
        guard let hit else { return nil }
        if let editing, editing.page == hit.page {
            if editing.turns(at: hit.point) { return .crosshair }
            if editing.grip(at: hit.point) != nil { return editing.resizeCursor }
            if editing.outer.contains(editing.local(hit.point)) { return editing.focused ? .openHand : .arrow }
        }
        return _block(at: hit) == nil && _near(hit) != nil ? .arrow : nil
    }

    func grabs(_ hit: PageHit, editor: DocumentEditor) -> Bool {
        guard let editing else { return true }
        return editing.page == hit.page && editing.owns(hit.point) || _block(at: hit) != nil || _near(hit) != nil
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        if let editing, editing.page == hit.page, editing.owns(hit.point) {
            if editing.turns(at: hit.point) {
                gesture = .turn(from: _bearing(hit.point), before: editing.place)
            } else {
                let handle = editing.grip(at: hit.point)
                let drag = FrameDrag(editing.frame, start: editing.local(hit.point), handle: handle)
                gesture = .frame(drag, limit: handle == nil ? 0 : editing.minWidth, snap: _snap(), before: editing.place)
            }
            return
        }
        let switching = isEditing
        commit()
        if let block = _block(at: hit) {
            let lines = UserDefaults.standard.bool(forKey: EditSettings.lines) != hit.event.modifierFlags.contains(.option)
            _open(lines ? block.line(at: hit.point) ?? block : block, hit: hit, focus: true)
        } else if let block = _near(hit) {
            _open(block, hit: hit, focus: false)
        } else if !switching {
            let snap = _snap(on: hit.page, angle: 0)
            let start = hit.event.modifierFlags.contains(.option) ? hit.point : _snapped(hit.point, snap, zoom: hit.zoom)
            gesture = .add(index: hit.index, start: start, end: start, snap: snap)
        }
        guard let editing else { return }
        gesture = .frame(FrameDrag(editing.frame, start: editing.local(hit.point)), limit: 0, snap: _snap(), before: editing.place)
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {
        let free = hit.event.modifierFlags.contains(.option)
        switch gesture {
        case let .add(index, start, _, snap) where index == hit.index:
            let end = free ? hit.point : _snapped(hit.point, snap, zoom: hit.zoom)
            gesture = .add(index: index, start: start, end: end, snap: snap)
            _guide(index, free ? [] : snap?.guides(CGRect(corners: start, end)) ?? [])
            editor.redraw(page: index)
        case let .frame(drag, limit, snap, _):
            guard let editing, editing.page == hit.page,
                  let lines = editing.drag(drag, limit: limit, snap: free ? nil : snap, to: editing.local(hit.point)) else { return }
            session.editor.redraw(page: editing.index)
            _guide(editing.index, lines)
        case let .turn(from, before):
            guard let editing, editing.page == hit.page else { return }
            var angle = before.angle + _bearing(hit.point) - from
            let step = hit.event.modifierFlags.contains(.shift) ? CGFloat.pi / 12 : .pi / 2
            let snapped = (angle / step).rounded() * step
            if step < .pi / 2 || !free && abs(angle - snapped) < .pi / 60 { angle = snapped }
            _turn(to: angle)
        default:
            break
        }
    }

    func end(_ hit: PageHit, editor: DocumentEditor) {
        let finished = gesture
        gesture = nil
        _guide(0, [])
        switch finished {
        case let .add(index, start, end, _):
            editor.redraw(page: index)
            let angle = CGFloat(hit.page.rotation) * .pi / 180
            let back = CGAffineTransform(rotationAngle: -angle)
            let rect = CGRect(corners: start.applying(back), end.applying(back))
            let place = TextPlacement(left: rect.minX, top: rect.maxY, width: rect.width > 8 ? rect.width : nil, angle: angle)
            _start(nil, hit: hit, place: place, focus: true)
        case let .frame(drag, _, _, before):
            guard let editing else { return }
            let moved = editing.frame != drag.original
            if moved { _record(before, name: drag.name) }
            if drag.handle != nil {
                _refocus()
            } else {
                _focus(moved || !editing.frame.contains(drag.start) ? nil : editing.index(at: hit.point))
            }
        case let .turn(_, before):
            guard let editing, editing.place.angle != before.angle else { return _refocus() }
            _record(before, name: String(localized: "Rotate"))
            _refocus()
        case nil:
            break
        }
    }

    func command(_ key: KeyCommand, editor: DocumentEditor) -> Bool {
        guard let editing, !editing.focused else { return false }
        if let step = KeyCommand.nudges[key] {
            _nudge(step)
            return true
        }
        switch key {
        case .deleteBackward, .deleteForward: _delete(String(localized: "Delete"))
        case .cancel: commit()
        case .newline: _focus(editing.string.utf16.count)
        default: return false
        }
        return true
    }

    func deactivate(editor: DocumentEditor) {
        commit()
        gesture = nil
        _guide(0, [])
        _highlight(nil)
    }

    func draw(on page: Page, zoom: CGFloat, in context: CGContext) {
        if case let .add(index, start, end, _) = gesture, page.index == index {
            EditSession.outline([CGRect(corners: start, end)], zoom: zoom, in: context)
        }
        if let guides, guides.index == page.index {
            FrameSnap.draw(guides.lines, zoom: zoom, in: context)
        }
        if let hovered, hovered.index == page.index {
            context.saveGState()
            context.concatenate(CGAffineTransform(rotationAngle: hovered.angle))
            EditSession.outline([hovered.frame], zoom: zoom, alpha: 0.6, in: context)
            context.restoreGState()
        }
        guard let editing, editing.page == page else { return }
        editing.draw(in: context)
    }

    func drawUnder(on page: Page, zoom: CGFloat, in context: CGContext) {
        guard let editing, editing.page == page, let block = editing.block else { return }
        let margin = (block.lines.map(\.size).max() ?? 0) / 2
        cover?.draw(over: block.glyphs.reduce(CGRect.null) { $0.union($1.bounds) }.insetBy(dx: -margin, dy: -margin), in: context)
    }

    func menu(for hit: PageHit, editor: DocumentEditor) -> [MenuNode] {
        if editing.map({ $0.page != hit.page || !$0.owns(hit.point) }) ?? true {
            commit()
            if let block = _block(at: hit) ?? _near(hit) { _open(block, hit: hit, focus: false) }
        }
        if let editing {
            let index = editing.frame.contains(editing.local(hit.point)) ? editing.index(at: hit.point) : editing.string.utf16.count
            let vertical = editing.place.vertical
            return [
                .action(String(localized: "Edit")) { [weak self] in self?._focus(index) },
                .divider,
                .action(String(localized: "Rotate Left")) { [weak self] in self?.rotate(left: true) },
                .action(String(localized: "Rotate Right")) { [weak self] in self?.rotate(left: false) },
                .action(String(localized: "Vertical Text"), checked: vertical) { [weak self] in self?.orient(vertical: !vertical) },
                .divider,
                .action(String(localized: "Cut")) { [weak self] in self?.perform(.cut, editor: editor) },
                .action(String(localized: "Copy")) { [weak self] in self?._copy() },
                .action(String(localized: "Delete")) { [weak self] in self?._delete(String(localized: "Delete")) }
            ]
        } else {
            return session.pasteItems(on: hit.index, at: hit.point)
        }
    }

    func can(_ command: PageCommand, editor: DocumentEditor) -> Bool {
        switch command {
        case .paste, .pasteAndMatchStyle: !isEditing && session.canPaste(matchingStyle: command == .pasteAndMatchStyle)
        case .duplicate: editing?.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        case .cut, .copy, .delete: editing?.focused == false
        case .selectAll: false
        }
    }

    func perform(_ command: PageCommand, editor: DocumentEditor) {
        switch command {
        case .paste, .pasteAndMatchStyle: session.paste(matchingStyle: command == .pasteAndMatchStyle)
        case .duplicate: _duplicate()
        case .copy: _copy()
        case .cut:
            _copy()
            _delete(String(localized: "Cut"))
        case .delete: _delete(String(localized: "Delete"))
        case .selectAll: break
        }
    }

    func commit() {
        guard let editing = _end() else { return }
        let text = editing.text
        let empty = text.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard dirty, editing.block != nil || !empty else { return }
        let name = editing.block == nil ? String(localized: "Add Text") : String(localized: "Edit Text")
        session.commit(on: editing.page, name: name) { _ in
            try ContentEditing.text(text, replacing: editing.block, in: editing.content, at: editing.place)
        }
    }

    func rotate(left: Bool) {
        guard let editing else { return }
        let before = editing.place
        _turn(to: before.angle + (left ? .pi / 2 : -.pi / 2))
        _record(before, name: String(localized: "Rotate"))
    }

    func orient(vertical: Bool) {
        guard let editing, editing.place.vertical != vertical else { return }
        let before = editing.place
        editing.place.vertical = vertical
        editing.place.ascent = nil
        editing.reflow()
        _turn(to: before.angle + (vertical ? -.pi / 2 : .pi / 2), around: editing.center)
        _record(before, name: String(localized: "Vertical Text"))
    }

    func apply(_ change: ContentTextChange) {
        editing?.apply(change)
        _sync()
    }

    private func _block(at hit: PageHit) -> ContentTextBlock? {
        session.blocks(of: hit.page).first { $0.contains(hit.point) }
    }

    private func _near(_ hit: PageHit) -> ContentTextBlock? {
        let slack = 10 / hit.zoom
        return session.blocks(of: hit.page).first {
            $0.frame.insetBy(dx: -slack, dy: -slack).contains(hit.point.applying($0.toPage.inverted()))
        }
    }

    private func _edits(_ block: ContentTextBlock, on page: Page) -> Bool {
        guard let editing, editing.page == page, let current = editing.block else { return false }
        return current.frame == block.frame && current.angle == block.angle
    }

    private func _highlight(_ hit: PageHit?) {
        var next: Hover?
        if let hit, let block = _block(at: hit) ?? _near(hit), !_edits(block, on: hit.page) {
            next = Hover(index: hit.index, frame: block.frame, angle: block.angle)
        }
        guard next != hovered else { return }
        let old = hovered
        hovered = next
        for index in Set([old?.index, next?.index].compactMap(\.self)) {
            session.editor.redraw(page: index)
        }
    }

    private func _cursor(for gesture: Gesture) -> Cursor {
        switch gesture {
        case .add, .turn: .crosshair
        case let .frame(drag, _, _, _): drag.handle == nil ? .closedHand : editing?.resizeCursor ?? .arrow
        }
    }

    private func _snap() -> FrameSnap? {
        editing.flatMap { _snap(on: $0.page, angle: $0.place.angle) }
    }

    private func _snap(on page: Page, angle: CGFloat) -> FrameSnap? {
        guard abs(remainder(angle, .pi / 2)) < 0.001 else { return nil }
        let back = CGAffineTransform(rotationAngle: -angle)
        let blocks = session.blocks(of: page).filter { !_edits($0, on: page) }.map { $0.frame.applying($0.toPage) }
        let images = session.content(of: page)?.images.map(\.frame) ?? []
        return FrameSnap(targets: ([page.cropBox] + blocks + images).map { $0.applying(back) })
    }

    private func _snapped(_ point: CGPoint, _ snap: FrameSnap?, zoom: CGFloat) -> CGPoint {
        guard let shift = snap?.offset(point, slack: 6 / zoom) else { return point }
        return CGPoint(x: point.x + shift.dx, y: point.y + shift.dy)
    }

    private func _guide(_ index: Int, _ lines: [(CGPoint, CGPoint)]) {
        if let guides { session.editor.redraw(page: guides.index) }
        guides = lines.isEmpty ? nil : (index, lines)
        if !lines.isEmpty { session.editor.redraw(page: index) }
    }

    private func _bearing(_ point: CGPoint) -> CGFloat {
        guard let center = editing?.center else { return 0 }
        return atan2(point.y - center.y, point.x - center.x)
    }

    private func _turn(to angle: CGFloat, around center: CGPoint? = nil) {
        guard let editing else { return }
        editing.turn(to: angle, around: center ?? editing.center)
        session.editor.redraw(page: editing.index)
    }

    private func _nudge(_ step: CGVector) {
        guard let editing else { return }
        let before = editing.place
        editing.shift(by: step)
        session.editor.redraw(page: editing.index)
        _record(before, name: String(localized: "Move"))
    }

    private func _record(_ before: TextPlacement, name: String) {
        guard let editing else { return }
        dirty = true
        editing.undo.registerUndo(withTarget: self) { tool in
            tool._restore(before, name: name)
        }
        editing.undo.setActionName(name)
        session.changed()
    }

    private func _restore(_ place: TextPlacement, name: String) {
        guard let editing else { return }
        _record(editing.place, name: name)
        editing.place = place
        editing.reflow()
        editing.layout()
        session.editor.redraw(page: editing.index)
    }

    private func _focus(_ caret: Int?) {
        guard let editing else { return }
        editing.focus(caret)
        _sync()
        session.editor.redraw(page: editing.index)
        session.changed()
    }

    private func _refocus() {
        guard let editing, editing.focused else { return }
        editing.view.takeFocus()
    }

    private func _copy() {
        guard let editing else { return }
        ContentClipboard.write(editing.text, width: editing.place.width)
    }

    private func _delete(_ name: String) {
        guard let editing = _end(), let block = editing.block else { return }
        session.commit(on: editing.page, name: name) { try ContentEditing.without(block.glyphs, in: $0) }
    }

    private func _duplicate() {
        guard let editing else { return }
        let text = editing.text
        let place = editing.place
        commit()
        session.paste(
            .text(text, width: place.width, angle: place.angle, vertical: place.vertical),
            on: editing.index,
            at: EditSession.nudge(editing.center, on: editing.page),
            name: String(localized: "Duplicate")
        )
    }

    private func _end() -> ContentTextBox? {
        guard let editing else { return nil }
        self.editing = nil
        cover = nil
        session.editor.host?.unhost(editing.canvas)
        session.typing = ContentTextStyle.stored
        session.editor.redraw(page: editing.index)
        session.changed()
        return editing
    }

    private func _open(_ block: ContentTextBlock, hit: PageHit, focus: Bool) {
        let place = TextPlacement(
            left: block.frame.minX,
            top: 0,
            width: block.frame.width + 2,
            angle: block.angle,
            vertical: block.vertical
        )
        _start(block, hit: hit, place: place, focus: focus)
    }

    private func _start(_ block: ContentTextBlock?, hit: PageHit, place: TextPlacement, focus: Bool) {
        guard let host = session.editor.host, let content = session.content(of: hit.page) else { return }
        cover = block.flatMap { block in PageCover(hit.page) { try ContentEditing.without(block.glyphs, in: content) } }
        let box = ContentTextBox(block, hit: hit, place: place, content: content, typing: session.typing.attributes)
        host.host(box.canvas, over: hit.page.cropBox, page: hit.index)
        _attach(box)
        box.canvas.onDetach = { [weak self] in self?.commit() }
        let geometry = PageGeometry(page: hit.page, zoom: hit.zoom)
        box.canvas.passes = { [weak self] in
            guard let editing = self?.editing else { return false }
            let point = geometry.pagePoint($0)
            return editing.focused ? editing.grip(at: point) != nil || editing.turns(at: point) : editing.owns(point)
        }
        editing = box
        dirty = false
        _layout()
        let caret = block == nil ? 0 : box.index(at: hit.point)
        _focus(focus ? caret : nil)
    }

    private func _sync() {
        if let style = editing?.style { session.typing = style }
    }

    private func _layout() {
        guard let editing, editing.layout() else { return }
        session.editor.redraw(page: editing.index)
    }

    private func _typed() {
        dirty = true
        _layout()
    }

    private func _substitute(_ text: String?, for font: Any?) -> PlatformFont? {
        guard let text, !text.isEmpty, let font = font as? PlatformFont, !FontResolver.canDisplay(text, with: font) else { return nil }
        let named = FontResolver.font(named: font.fontName, size: font.pointSize)
        return named.flatMap { FontResolver.canDisplay(text, with: $0) ? $0 : nil }
            ?? PlatformFont(name: EditSettings.defaultFontName, size: font.pointSize)
    }
}

#if os(macOS)
extension ContentTextTool: NSTextViewDelegate {
    private func _attach(_ box: ContentTextBox) {
        box.view.delegate = self
    }

    func textDidChange(_ notification: Notification) {
        _typed()
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        _sync()
    }

    func textView(_ view: NSTextView, shouldChangeTextIn range: NSRange, replacementString text: String?) -> Bool {
        if let font = _substitute(text, for: view.typingAttributes[.font]) { view.typingAttributes[.font] = font }
        return true
    }

    func textView(_ view: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard KeyCommand(selector) == .cancel else { return false }
        commit()
        return true
    }

    func undoManager(for view: NSTextView) -> UndoManager? {
        editing?.undo
    }
}
#else
extension ContentTextTool: UITextViewDelegate {
    private func _attach(_ box: ContentTextBox) {
        box.view.delegate = self
        box.view.onCancel = { [weak self] in self?.commit() }
    }

    func textViewDidChange(_ view: UITextView) {
        _typed()
    }

    func textViewDidChangeSelection(_ view: UITextView) {
        _sync()
    }

    func textView(_ view: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        if let font = _substitute(text, for: view.typingAttributes[.font]) { view.typingAttributes[.font] = font }
        return true
    }
}
#endif
