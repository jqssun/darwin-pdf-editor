import AppKit

@MainActor
protocol PointerBacked: PageTool {
    var pointer: PointerTool { get }
}

extension PointerBacked {
    var cursor: NSCursor {
        pointer.cursor
    }

    func hover(_ hit: PageHit?, editor: DocumentEditor) -> NSCursor? {
        pointer.hover(hit, editor: editor)
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        pointer.begin(hit, editor: editor)
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {
        pointer.drag(hit, editor: editor)
    }

    func end(_ hit: PageHit, editor: DocumentEditor) {
        pointer.end(hit, editor: editor)
    }

    func deactivate(editor: DocumentEditor) {
        pointer.deactivate(editor: editor)
    }

    func command(_ selector: Selector, editor: DocumentEditor) -> Bool {
        pointer.command(selector, editor: editor)
    }

    func drawMarks(on page: Page, zoom: CGFloat, active: Bool, in context: CGContext) {
        pointer.drawMarks(on: page, zoom: zoom, active: active, in: context)
    }

    func draw(on page: Page, zoom: CGFloat, in context: CGContext) {
        pointer.draw(on: page, zoom: zoom, in: context)
    }
}

@MainActor
final class PointerTool: PageTool {
    private enum Gesture {
        case frame(FrameDrag, sources: [Annot]?)
        case resize(Annot, FrameDrag)
        case end(Annot, atStart: Bool)
        case text
        case link(Annot, inside: Bool)
        case button(Annot, inside: Bool)
        case note(Annot, start: CGPoint, origin: CGRect)
    }

    private enum Grip {
        case frame(FrameHandle)
        case end(atStart: Bool)
    }

    let text: TextSelectTool
    private lazy var notes = NoteTool(settings: .shared)
    private lazy var texts = TextBoxTool(settings: .shared)
    private(set) var selection: [Annot] = []
    private(set) var selectedIndex = 0
    private var gesture: Gesture?
    private var original: [AnnotationShape] = []
    private var live = false
    private var editsOnRelease = false

    init(text: TextSelectTool) {
        self.text = text
    }

    var selected: Annot? {
        selection.count == 1 ? selection.first : nil
    }

    var cursor: NSCursor {
        .arrow
    }

    func hover(_ hit: PageHit?, editor: DocumentEditor) -> NSCursor? {
        switch gesture {
        case .frame:
            return .closedHand
        case let .resize(annotation, drag):
            guard let page = annotation.page, let handle = drag.handle else { return nil }
            return (hit.map { drag.corner(at: $0.point) } ?? handle).cursor(on: page)
        case .end:
            return .arrow
        case .text:
            return NSCursor.current
        case .link, .button:
            return .pointingHand
        case .note:
            return .closedHand
        case nil:
            break
        }
        guard let hit else { return nil }
        if let (_, grip) = _grip(at: hit) {
            if case let .frame(handle) = grip { return handle.cursor(on: hit.page) }
            return .arrow
        }
        if selection.contains(where: { $0.page == hit.page && AnnotationHit.onText($0, at: hit.point) }) { return .iBeam }
        if AnnotationHit.shape(at: hit) != nil { return .openHand }
        return _area(hit, editor: editor)
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        notes.field?.commit()
        texts.field?.commit()
        editor.formFiller.end(editor: editor)
        editsOnRelease = false
        gesture = nil
        switch hit.event.clickCount {
        case 2:
            if let found = AnnotationHit.shape(at: hit), found.annot.subtype == "FreeText" {
                deselect(editor: editor)
                _edit(hit, editor: editor)
                return
            }
            deselect(editor: editor)
        case 3...:
            deselect(editor: editor)
        default:
            if _press(hit, editor: editor) { return }
            deselect(editor: editor)
        }
        _pressPage(hit, editor: editor)
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {
        guard let gesture else { return }
        switch gesture {
        case .text:
            text.drag(hit, editor: editor)
        case let .frame(drag, _):
            let point = editor.host?.point(of: hit.event, on: selectedIndex) ?? hit.point
            _live(editor)
            _move(original, by: _step(from: drag.start, to: point, flags: hit.event.modifierFlags, zoom: hit.zoom, editor: editor))
            editor.redraw(page: selectedIndex)
        case let .resize(annotation, drag):
            guard let shape = original.first else { return }
            let point = editor.host?.point(of: hit.event, on: selectedIndex) ?? hit.point
            _live(editor)
            if annotation.subtype == "FreeText", let handle = drag.handle {
                shape.widen(annotation, handle: handle, to: point)
            } else {
                shape.apply(to: annotation, bounds: drag.resize(annotation.subtype, to: point, flags: hit.event.modifierFlags))
            }
            editor.redraw(page: selectedIndex)
        case let .end(annotation, atStart):
            let point = editor.host?.point(of: hit.event, on: selectedIndex) ?? hit.point
            guard let shape = original.first,
                  let line = shape.moving(atStart: atStart, to: point, flags: hit.event.modifierFlags) else { return }
            _live(editor)
            shape.apply(to: annotation, line: line)
            editor.redraw(page: selectedIndex)
        case let .link(annotation, inside):
            let now = annotation.page == hit.page && annotation.rect.contains(hit.point)
            guard now != inside else { return }
            self.gesture = .link(annotation, inside: now)
            hit.page.index.map(editor.redraw(page:))
        case let .button(annotation, _):
            self.gesture = .button(annotation, inside: annotation.page == hit.page && annotation.rect.contains(hit.point))
        case let .note(annotation, start, origin):
            guard let page = annotation.page, let index = page.index else { return }
            let point = editor.host?.point(of: hit.event, on: index) ?? hit.point
            guard point != start else { return }
            _live(editor)
            let crop = page.cropBox
            let moved = origin.offsetBy(dx: point.x - start.x, dy: point.y - start.y)
            annotation.rect = CGRect(
                x: min(max(moved.minX, crop.minX), crop.maxX - moved.width),
                y: min(max(moved.minY, crop.minY), crop.maxY - moved.height),
                width: moved.width,
                height: moved.height
            )
            editor.redraw(page: index)
        }
    }

    func end(_ hit: PageHit, editor: DocumentEditor) {
        let edits = editsOnRelease
        let finished = gesture
        defer {
            gesture = nil
            original = []
            live = false
            editsOnRelease = false
        }
        switch finished {
        case .text:
            text.end(hit, editor: editor)
        case let .frame(drag, sources):
            let name = sources == nil ? drag.name : String(localized: "Duplicate")
            if _settle(selection.map(\.rect) != original.map(\.bounds), name, editor: editor) { return }
            if let sources { select(sources, on: selectedIndex, editor: editor) }
            if edits { _edit(hit, editor: editor) }
        case let .resize(annotation, drag):
            if _settle(annotation.rect != original.first?.bounds, drag.name, editor: editor) { ImageStamps.shared.remember(annotation) }
        case let .end(annotation, _):
            _settle(annotation.rect != original.first?.bounds, String(localized: "Resize"), editor: editor)
        case let .link(annotation, inside):
            annotation.page?.index.map(editor.redraw(page:))
            if inside { editor.follow(annotation) }
        case let .button(annotation, inside):
            if inside { editor.formFiller.activate(annotation, editor: editor) }
        case let .note(annotation, _, origin):
            if !_settle(annotation.rect != origin, String(localized: "Change of Note Bounds"), editor: editor) { note(
                annotation,
                editor: editor
            ) }
        case nil:
            break
        }
    }

    func note(_ annot: Annot, editor: DocumentEditor) {
        guard let page = annot.page else { return }
        notes.open(annot, at: CGPoint(x: annot.rect.midX, y: annot.rect.midY), on: page, editor: editor)
    }

    func note(at hit: PageHit, editor: DocumentEditor) {
        notes.open(nil, at: hit.point, on: hit.page, editor: editor)
    }

    func type(at hit: PageHit, editor: DocumentEditor) {
        texts.open(hit, editor: editor)
    }

    func deactivate(editor: DocumentEditor) {
        deselect(editor: editor)
        text.deactivate(editor: editor)
        notes.deactivate(editor: editor)
        texts.deactivate(editor: editor)
    }

    func select(_ annotation: Annot, on index: Int, editor: DocumentEditor) {
        select([annotation], on: index, editor: editor)
    }

    func select(_ annotations: [Annot], on index: Int, editor: DocumentEditor) {
        let previous = selectedIndex
        selection = annotations
        selectedIndex = index
        editor.objectWillChange.send()
        editor.redraw(page: previous)
        editor.redraw(page: index)
    }

    func deselect(editor: DocumentEditor) {
        guard !selection.isEmpty else { return }
        select([], on: selectedIndex, editor: editor)
    }

    func delete(editor: DocumentEditor, name: String = String(localized: "Delete")) {
        guard !selection.isEmpty else { return }
        let removed = selection
        deselect(editor: editor)
        editor.remove(removed, name: name)
    }

    func prune(editor: DocumentEditor) {
        let kept = selection.filter { $0.page != nil }
        if kept.count < selection.count { select(kept, on: selectedIndex, editor: editor) }
    }

    static func selectable(_ annotation: Annot) -> Bool {
        annotation.isVisible && annotation.isEditable
    }

    private func _press(_ hit: PageHit, editor: DocumentEditor) -> Bool {
        if let (annotation, grip) = _grip(at: hit) {
            original = [AnnotationShape(annotation)]
            switch grip {
            case let .frame(handle): gesture = .resize(annotation, FrameDrag(annotation.selectionFrame, start: hit.point, handle: handle))
            case let .end(atStart): gesture = .end(annotation, atStart: atStart)
            }
            return true
        }
        guard var found = AnnotationHit.shape(at: hit) else { return false }
        if found.onText {
            if selection.contains(found.annot) {
                select(found.annot, on: hit.index, editor: editor)
                editsOnRelease = true
            } else if found.annot.attributedText.length == 0 {
                guard let other = AnnotationHit.shape(at: hit, text: false) else { return false }
                found = other
            }
        }
        let flags = hit.event.modifierFlags.intersection([.shift, .option, .command])
        var sources: [Annot]?
        if flags == .shift {
            _toggle(found.annot, on: hit.index, editor: editor)
        } else {
            if !selection.contains(found.annot) { select(found.annot, on: hit.index, editor: editor) }
            if flags.contains(.option) {
                sources = selection
                _duplicate(editor: editor)
            }
        }
        original = selection.map(AnnotationShape.init)
        gesture = .frame(FrameDrag(found.annot.rect, start: hit.point), sources: sources)
        return true
    }

    private func _pressPage(_ hit: PageHit, editor: DocumentEditor) {
        if let annotation = AnnotationHit.top(at: hit) {
            switch annotation.subtype {
            case "Link":
                gesture = .link(annotation, inside: true)
                editor.redraw(page: hit.index)
                return
            case "Text" where annotation.popup != nil:
                gesture = .note(annotation, start: hit.point, origin: annotation.rect)
                return
            case "Widget" where annotation.isActive:
                text.deactivate(editor: editor)
                if [.checkbox, .radio, .push].contains(annotation.field.kind) {
                    editor.formFiller.press(annotation, editor: editor)
                    gesture = .button(annotation, inside: true)
                } else {
                    _ = editor.formFiller.handle(hit, editor: editor)
                }
                return
            default:
                break
            }
        }
        gesture = .text
        text.begin(hit, editor: editor)
    }

    @discardableResult
    private func _settle(_ changed: Bool, _ name: String, editor: DocumentEditor) -> Bool {
        guard live else { return false }
        if changed { editor.commit(name) } else { editor.cancel() }
        return changed
    }

    private func _live(_ editor: DocumentEditor) {
        guard !live else { return }
        editor.begin()
        live = true
    }

    private func _edit(_ hit: PageHit, editor: DocumentEditor) {
        deselect(editor: editor)
        texts.open(hit, editor: editor)
        texts.field?.press(hit.event)
    }

    private func _duplicate(editor: DocumentEditor) {
        _live(editor)
        let copies = AnnotationClipboard.duplicate(selection, editor: editor)
        if !copies.isEmpty { select(copies, on: selectedIndex, editor: editor) }
    }

    private func _toggle(_ annotation: Annot, on index: Int, editor: DocumentEditor) {
        guard index == selectedIndex else { return select(annotation, on: index, editor: editor) }
        select(selection.contains(annotation) ? selection.filter { $0 != annotation } : selection + [annotation], on: index, editor: editor)
    }

    private func _step(
        from start: CGPoint,
        to point: CGPoint,
        flags: NSEvent.ModifierFlags,
        zoom: CGFloat,
        editor: DocumentEditor
    ) -> CGVector {
        var point = point
        if let visible = editor.host?.visibleRect(on: selectedIndex) {
            let view = visible.insetBy(dx: 16 / zoom, dy: 16 / zoom)
            let edges = original.map(\.extent)
            if let maxLeft = edges.map(\.minX).max(), let minRight = edges.map(\.maxX).min(),
               let maxBottom = edges.map(\.minY).max(), let minTop = edges.map(\.maxY).min()
            {
                point.x = min(max(point.x, view.minX - (minRight - start.x)), view.maxX + (start.x - maxLeft))
                point.y = min(max(point.y, view.minY - (minTop - start.y)), view.maxY + (start.y - maxBottom))
            }
        }
        if flags.intersection([.shift, .control, .option, .command]) == .shift {
            if abs(start.x - point.x) > abs(start.y - point.y) { point.y = start.y } else { point.x = start.x }
        }
        return CGVector(dx: point.x - start.x, dy: point.y - start.y)
    }

    private func _nudge(by step: CGVector, editor: DocumentEditor) {
        editor.perform(String(localized: "Move")) { _move(selection.map(AnnotationShape.init), by: step) }
    }

    private func _move(_ shapes: [AnnotationShape], by step: CGVector) {
        for (annotation, shape) in zip(selection, shapes) {
            shape.apply(to: annotation, bounds: shape.bounds.offsetBy(dx: step.dx, dy: step.dy))
        }
    }

    private func _grip(at hit: PageHit) -> (Annot, Grip)? {
        guard hit.page.cropBox.contains(hit.point) else { return nil }
        let reach = 9 * 1.25 / hit.zoom
        for annotation in hit.page.annots.reversed() where selection.contains(annotation)
            && annotation.rect.insetBy(dx: -reach, dy: -reach).contains(hit.point)
        {
            if annotation.subtype == "Line", let line = annotation.line {
                for (end, atStart) in [(line.start, true), (line.end, false)] where end.distance(to: hit.point) <= reach {
                    return (annotation, .end(atStart: atStart))
                }
            }
            let frame = annotation.selectionFrame
            if let handle = annotation.handles.first(where: { handle in
                let spot = handle.rect(around: frame, zoom: hit.zoom)
                return CGPoint(x: spot.midX, y: spot.midY).distance(to: hit.point) <= reach
            }) {
                return (annotation, .frame(handle))
            }
        }
        return nil
    }

    private func _area(_ hit: PageHit, editor: DocumentEditor) -> NSCursor {
        let top = AnnotationHit.top(at: hit)
        let widget = top.flatMap { $0.isActive ? $0.field : nil }
        if top?.subtype == "Text" { return NSEvent.pressedMouseButtons & 1 == 0 ? .openHand : .closedHand }
        if top?.subtype == "Link" || widget.map({ $0.kind != .text }) == true { return .pointingHand }
        if hit.event.modifierFlags.contains(.option) { return .crosshair }
        return widget != nil || _onText(hit, editor: editor) ? .iBeam : .arrow
    }

    private func _onText(_ hit: PageHit, editor: DocumentEditor) -> Bool {
        guard let page = editor.textPage(at: hit.index), let line = page.selectionForLine(at: hit.point),
              line.string?.isEmpty == false else { return false }
        return line.bounds(for: page).insetBy(dx: -2, dy: -2).contains(hit.point)
    }
}

extension PointerTool {
    func command(_ selector: Selector, editor: DocumentEditor) -> Bool {
        guard !selection.isEmpty else { return false }
        if let step = KeyBindings.nudges[selector] {
            _nudge(by: step, editor: editor)
            return true
        }
        switch selector {
        case #selector(NSResponder.deleteBackward(_:)), #selector(NSResponder.deleteForward(_:)): delete(editor: editor)
        case #selector(NSResponder.cancelOperation(_:)): deselect(editor: editor)
        default: return false
        }
        return true
    }

    func drawMarks(on page: Page, zoom: CGFloat, active: Bool, in context: CGContext) {
        text.drawMarks(on: page, zoom: zoom, active: active, in: context)
        guard case let .link(link, inside: true) = gesture, link.page == page, ["I", nil].contains(link.value("H").name) else { return }
        context.setFillColor(NSColor.selectedTextBackgroundColor.light)
        context.addPath(link.dict["Border"] == nil ? AnnotationHit.pill(link.rect) : CGPath(rect: link.rect, transform: nil))
        context.fillPath()
    }

    func draw(on page: Page, zoom: CGFloat, in context: CGContext) {
        if case let .link(link, inside: true) = gesture, link.page == page, link.value("H").name == "O" {
            context.setStrokeColor(NSColor.white.cgColor)
            context.setBlendMode(.copy)
            context.addPath(AnnotationHit.pill(link.rect.insetBy(dx: 0.5, dy: 0.5)))
            context.strokePath()
            context.setBlendMode(.normal)
        }
        for annotation in selection where annotation.page == page {
            FrameHandle.draw(around: annotation.selectionFrame, zoom: zoom, in: context, handles: annotation.handles)
            if let line = annotation.line, annotation.subtype == "Line" {
                for end in [line.start, line.end] {
                    FrameHandle.draw(
                        around: CGRect(origin: end, size: .zero),
                        zoom: zoom,
                        in: context,
                        handles: [.minXMinY],
                        outline: false
                    )
                }
            }
        }
    }

    func menu(for hit: PageHit, editor: DocumentEditor) -> NSMenu? {
        notes.field?.commit()
        texts.field?.commit()
        let target = hit.annotation { !["Popup", "Widget"].contains($0.subtype) }.flatMap { Self.selectable($0) ? $0 : nil }
        if let target, !selection.contains(target) { select(target, on: hit.index, editor: editor) }
        let grouped = selection.count > 1 && hit.index == selectedIndex
            && selection.reduce(CGRect.null) { $0.union($1.rect) }.contains(hit.point)
        if target != nil || grouped {
            let nodes = ContextMenu.annotations(selection, editor: editor)
            return nodes.isEmpty ? nil : NSMenu(nodes: nodes)
        }
        deselect(editor: editor)
        if !text.contains(hit) {
            if _onText(hit, editor: editor) { text.selectWord(hit, editor: editor) } else { text.deactivate(editor: editor) }
        }
        if let selection = text.selection { return ContextMenu.text(selection, editor: editor) }
        return ContextMenu.page(hit, editor: editor)
    }

    func can(_ command: PageCommand, editor: DocumentEditor) -> Bool {
        switch command {
        case .copy, .cut: AnnotationClipboard.canCopy(selection)
        case .paste: AnnotationClipboard.canPaste()
        case .delete: !selection.isEmpty
        case .selectAll: true
        case .pasteAndMatchStyle, .duplicate: false
        }
    }

    func perform(_ command: PageCommand, editor: DocumentEditor) {
        switch command {
        case .copy:
            AnnotationClipboard.write(selection)
        case .cut:
            AnnotationClipboard.write(selection)
            delete(editor: editor, name: String(localized: "Cut"))
        case .paste:
            guard let spot = editor.host?.visibleCenter, let page = editor.doc.page(at: spot.index) else { return }
            AnnotationClipboard.paste(at: spot.point, on: page, editor: editor)
        case .delete:
            delete(editor: editor)
        case .selectAll:
            let all = editor.doc.page(at: selectedIndex)?.annots.filter(\.isManaged) ?? []
            if !selection.isEmpty, !all.isEmpty {
                select(all, on: selectedIndex, editor: editor)
            } else {
                text.selectAll(editor: editor)
            }
        case .pasteAndMatchStyle, .duplicate:
            break
        }
    }
}
