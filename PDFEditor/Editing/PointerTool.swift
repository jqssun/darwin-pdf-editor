import CoreGraphics

@MainActor
final class PointerTool: PageTool {
    private enum Gesture {
        case frame(FrameDrag, sources: [Annot]?)
        case resize(Annot, FrameDrag)
        case end(Annot, atStart: Bool)
        case handle(Annot, AKShapeHandle)
        case text
        case link(LinkTarget, inside: Bool)
        case button(Annot, inside: Bool)
        case note(Annot, start: CGPoint, origin: CGRect)
    }

    private enum Grip {
        case frame(FrameHandle)
        case end(atStart: Bool)
        case handle(AKShapeHandle)
    }

    let text: TextSelectTool
    private lazy var notes = NoteTool(settings: .shared)
    private lazy var texts = TextBoxTool(settings: .shared)
    private lazy var shapeTexts = AKShapeTextTool(settings: .shared)
    private(set) var selection: [Annot] = []
    private(set) var selectedIndex = 0
    var outset: CGFloat = 0
    private var gesture: Gesture?
    private var original: [AnnotationShape] = []
    private var live = false
    private var editsOnRelease = false
    private var guides: AlignmentGuides? {
        didSet { oldValue?.stop() }
    }

    init(text: TextSelectTool) {
        self.text = text
    }

    var selected: Annot? {
        selection.count == 1 ? selection.first : nil
    }

    var cursor: Cursor {
        .arrow
    }

    var creates: Bool {
        false
    }

    func hover(_ hit: PageHit?, editor: DocumentEditor) -> Cursor? {
        switch gesture {
        case .frame:
            return .closedHand
        case let .resize(annotation, drag):
            guard let page = annotation.page, let handle = drag.handle else { return nil }
            return (hit.map { drag.corner(at: $0.point) } ?? handle).cursor(on: page)
        case .end, .handle:
            return .arrow
        case .text:
            return Cursor.current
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

    func grabs(_ hit: PageHit, editor: DocumentEditor) -> Bool {
        if _grip(at: hit) != nil || AnnotationHit.shape(at: hit) != nil { return true }
        guard let top = AnnotationHit.top(at: hit) else { return false }
        return top.subtype == "Text" && top.popup != nil && _link(at: hit, top: top, editor: editor) == nil
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        _reset(editor)
        switch hit.event.clickCount {
        case 2:
            deselect(editor: editor)
            let found = AnnotationHit.editable(at: hit)
            if found?.subtype == "FreeText" { return edit(at: hit, editor: editor) }
            if let found, found.holdsAKText { return shapeTexts.open(found, at: hit, editor: editor) }
        case 3...:
            deselect(editor: editor)
        default:
            if _press(hit, editor: editor) { return }
            deselect(editor: editor)
        }
        _pressPage(hit, top: AnnotationHit.top(at: hit), editor: editor)
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {
        guard let gesture else { return }
        switch gesture {
        case .text:
            text.drag(hit, editor: editor)
        case let .frame(drag, _):
            let point = editor.host?.point(of: hit.event, on: selectedIndex) ?? hit.point
            guides?.rerun = { [weak self] in self?.drag(hit, editor: editor) }
            _live(editor)
            _move(original, by: _step(from: drag.start, to: point, event: hit.event, zoom: hit.zoom, editor: editor))
            editor.redraw(page: selectedIndex)
        case let .resize(annotation, drag):
            guard let shape = original.first else { return }
            var point = shape.local(editor.host?.point(of: hit.event, on: selectedIndex) ?? hit.point)
            if outset > 0, let handle = drag.handle {
                let spot = handle.point(on: drag.original)
                point = CGPoint(x: point.x - drag.start.x + spot.x, y: point.y - drag.start.y + spot.y)
            }
            _live(editor)
            if annotation.subtype == "FreeText", let handle = drag.handle {
                shape.widen(annotation, handle: handle, to: point)
            } else {
                let flags = hit.event.modifierFlags
                shape.apply(
                    to: annotation,
                    bounds: shape.reframe(drag.resize(annotation.aspect, to: point, flags: flags)),
                    flip: drag.flips(to: point, centered: flags.contains(.option))
                )
            }
            editor.redraw(page: selectedIndex)
        case let .end(annotation, atStart):
            let point = editor.host?.point(of: hit.event, on: selectedIndex) ?? hit.point
            guard let shape = original.first,
                  let line = shape.moving(atStart: atStart, to: point, flags: hit.event.modifierFlags) else { return }
            _live(editor)
            shape.apply(to: annotation, line: line)
            editor.redraw(page: selectedIndex)
        case let .handle(annotation, handle):
            _live(editor)
            annotation.drag(handle, to: annotation.akLocal(editor.host?.point(of: hit.event, on: selectedIndex) ?? hit.point))
            editor.redraw(page: selectedIndex)
        case let .link(target, inside):
            let now = target.contains(hit)
            guard now != inside else { return }
            self.gesture = .link(target, inside: now)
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
            _dropGuides(editor)
        }
        switch finished {
        case .text:
            text.end(hit, editor: editor)
        case let .frame(drag, sources):
            let name = sources == nil ? drag.name : String(localized: "Duplicate")
            if _settle(selection.map(\.rect) != original.map(\.bounds), name, editor: editor) { return }
            if let sources { select(sources, on: selectedIndex, editor: editor) }
            if edits { edit(at: hit, editor: editor) }
        case let .resize(annotation, drag):
            if _settle(annotation.rect != original.first?.bounds, drag.name, editor: editor) { ImageStamps.shared.remember(annotation) }
        case let .end(annotation, _), let .handle(annotation, _):
            _settle(annotation.isEdited, String(localized: "Resize"), editor: editor)
        case let .link(target, inside):
            target.page.index.map(editor.redraw(page:))
            if inside { target.follow(editor: editor) }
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

    func hold(_ hit: PageHit, target: Annot?, editor: DocumentEditor) {
        _reset(editor)
        if _resize(hit) { return }
        if let annotation = _holding(hit) { return _grab(annotation, at: hit, sources: nil, editor: editor) }
        _pressPage(hit, top: target, editor: editor)
    }

    func holds(_ hit: PageHit) -> Bool {
        _grip(at: hit) != nil || _holding(hit) != nil
    }

    func tap(_ hit: PageHit, target: Annot?, editor: DocumentEditor) {
        _reset(editor)
        _pressPage(hit, top: target, editor: editor)
        end(hit, editor: editor)
    }

    func edit(at hit: PageHit, editor: DocumentEditor) {
        deselect(editor: editor)
        texts.open(hit, editor: editor)
        texts.field?.press(hit.event)
    }

    func endEditing() {
        notes.field?.commit()
        texts.field?.commit()
        shapeTexts.field?.commit()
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
        guides = nil
        deselect(editor: editor)
        text.deactivate(editor: editor)
        notes.deactivate(editor: editor)
        texts.deactivate(editor: editor)
        shapeTexts.deactivate(editor: editor)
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

    func duplicate(editor: DocumentEditor) {
        _duplicate(nudge: 10 / (editor.host?.fitWidthZoom ?? 1), editor: editor)
    }

    func prune(editor: DocumentEditor) {
        let kept = selection.filter { $0.page != nil }
        if kept.count < selection.count { select(kept, on: selectedIndex, editor: editor) }
    }

    static func selectable(_ annotation: Annot) -> Bool {
        annotation.isVisible && annotation.isEditable
    }

    static func target(at hit: PageHit) -> Annot? {
        hit.annotation { !["Popup", "Widget"].contains($0.subtype) }.flatMap { selectable($0) ? $0 : nil }
    }

    private func _reset(_ editor: DocumentEditor) {
        endEditing()
        editor.formFiller.end(editor: editor)
        editsOnRelease = false
        gesture = nil
        guides = nil
    }

    private func _resize(_ hit: PageHit) -> Bool {
        guard let (annotation, grip) = _grip(at: hit) else { return false }
        original = [AnnotationShape(annotation)]
        switch grip {
        case let .frame(handle):
            gesture = .resize(annotation, FrameDrag(annotation.selectionFrame, start: annotation.akLocal(hit.point), handle: handle))
        case let .end(atStart): gesture = .end(annotation, atStart: atStart)
        case let .handle(handle): gesture = .handle(annotation, handle)
        }
        return true
    }

    private func _holding(_ hit: PageHit) -> Annot? {
        selection.last { $0.page == hit.page && _outer($0, zoom: hit.zoom).contains($0.akLocal(hit.point)) }
    }

    private func _outer(_ annotation: Annot, zoom: CGFloat) -> CGRect {
        let pad = annotation.isResizable ? outset / zoom : 0
        return annotation.selectionFrame.insetBy(dx: -pad, dy: -pad)
    }

    private func _grab(_ annotation: Annot, at hit: PageHit, sources: [Annot]?, editor: DocumentEditor) {
        original = selection.map(AnnotationShape.init)
        gesture = .frame(FrameDrag(annotation.rect, start: hit.point), sources: sources)
        guides = editor.host.flatMap { AlignmentGuides(selection, on: hit.page, index: hit.index, host: $0) }
    }

    private func _press(_ hit: PageHit, editor: DocumentEditor) -> Bool {
        if _resize(hit) { return true }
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
                _live(editor)
                _duplicate(editor: editor)
            }
        }
        _grab(found.annot, at: hit, sources: sources, editor: editor)
        return true
    }

    private func _pressPage(_ hit: PageHit, top: Annot?, editor: DocumentEditor) {
        if let link = _link(at: hit, top: top, editor: editor) {
            gesture = .link(link, inside: true)
            editor.redraw(page: hit.index)
            return
        }
        if let annotation = top {
            switch annotation.subtype {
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

    private func _dropGuides(_ editor: DocumentEditor) {
        guard guides != nil else { return }
        guides = nil
        editor.redraw(page: selectedIndex)
    }

    private func _live(_ editor: DocumentEditor) {
        guard !live else { return }
        editor.begin()
        live = true
    }

    private func _duplicate(nudge: CGFloat = 0, editor: DocumentEditor) {
        let copies = AnnotationClipboard.duplicate(selection, nudge: nudge, editor: editor)
        if !copies.isEmpty { select(copies, on: selectedIndex, editor: editor) }
    }

    private func _toggle(_ annotation: Annot, on index: Int, editor: DocumentEditor) {
        guard index == selectedIndex else { return select(annotation, on: index, editor: editor) }
        select(selection.contains(annotation) ? selection.filter { $0 != annotation } : selection + [annotation], on: index, editor: editor)
    }
}

extension PointerTool {
    private func _step(
        from start: CGPoint,
        to point: CGPoint,
        event: PointerEvent,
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
        point = guides?.snap(point, event: event) ?? point
        if event.modifierFlags.intersection([.shift, .control, .option, .command]) == .shift {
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
        let reach = (outset > 0 ? 10 : 9 * 1.25) / hit.zoom
        let pad = reach + outset / hit.zoom
        for annotation in hit.page.annots.reversed() where selection.contains(annotation)
            && annotation.rect.insetBy(dx: -pad, dy: -pad).contains(hit.point)
        {
            if annotation.subtype == "Line", let line = annotation.line {
                for (end, atStart) in [(line.start, true), (line.end, false)] where end.distance(to: hit.point) <= reach {
                    return (annotation, .end(atStart: atStart))
                }
            }
            let frame = _outer(annotation, zoom: hit.zoom)
            let point = annotation.akLocal(hit.point)
            if let handle = annotation.akHandle(at: point, zoom: hit.zoom, alone: selection.count == 1) {
                return (annotation, .handle(handle))
            }
            if let handle = annotation.handles.first(where: { handle in
                guard outset == 0 else {
                    let spot = handle.point(on: frame)
                    return abs(spot.x - point.x) <= reach && abs(spot.y - point.y) <= reach
                }
                let spot = handle.rect(around: frame, zoom: hit.zoom)
                return CGPoint(x: spot.midX, y: spot.midY).distance(to: point) <= reach
            }) {
                return (annotation, .frame(handle))
            }
        }
        return nil
    }

    private func _link(at hit: PageHit, top: Annot?, editor: DocumentEditor) -> LinkTarget? {
        top.flatMap(LinkTarget.init) ?? editor.links.target(at: hit, editor: editor)
    }

    private func _area(_ hit: PageHit, editor: DocumentEditor) -> Cursor {
        let top = AnnotationHit.top(at: hit)
        let widget = top.flatMap { $0.isActive ? $0.field : nil }
        if _link(at: hit, top: top, editor: editor) != nil || widget.map({ $0.kind != .text }) == true { return .pointingHand }
        if top?.subtype == "Text" { return hit.event.isPressed ? .closedHand : .openHand }
        if hit.event.modifierFlags.contains(.option) { return .crosshair }
        return widget != nil || isOnText(hit, editor: editor) ? .iBeam : .arrow
    }

    func isOnText(_ hit: PageHit, editor: DocumentEditor) -> Bool {
        guard let page = editor.textPage(at: hit.index), let line = page.selectionForLine(at: hit.point),
              line.string?.isEmpty == false else { return false }
        return line.bounds(for: page).insetBy(dx: -2, dy: -2).contains(hit.point)
    }
}

extension PointerTool {
    func command(_ key: KeyCommand, editor: DocumentEditor) -> Bool {
        guard !selection.isEmpty else { return false }
        if let step = KeyCommand.nudges[key] {
            _nudge(by: step, editor: editor)
            return true
        }
        switch key {
        case .deleteBackward, .deleteForward: delete(editor: editor)
        case .cancel: deselect(editor: editor)
        default: return false
        }
        return true
    }

    func drawMarks(on page: Page, zoom: CGFloat, active: Bool, in context: CGContext) {
        text.drawMarks(on: page, zoom: zoom, active: active, in: context)
        guard case let .link(link, inside: true) = gesture, link.page == page, ["I", nil].contains(link.mode) else { return }
        context.setFillColor(PlatformColor.selectedTextBackground.light)
        context.addPath(link.highlight)
        context.fillPath()
    }

    func draw(on page: Page, zoom: CGFloat, in context: CGContext) {
        if case let .link(link, inside: true) = gesture, link.page == page, link.mode == "O" {
            context.setStrokeColor(PlatformColor.white.cgColor)
            context.setBlendMode(.copy)
            context.addPath(link.outline)
            context.strokePath()
            context.setBlendMode(.normal)
        }
        guides?.draw(on: page, zoom: zoom, in: context)
        shapeTexts.draw(on: page, in: context)
        drawSelection(on: page, zoom: zoom, in: context)
    }

    func drawSelection(on page: Page, zoom: CGFloat, in context: CGContext) {
        for annotation in selection where annotation.page == page {
            #if os(iOS)
            if !TouchAnnotation.movable(annotation) {
                TouchAnnotation.outline(annotation, zoom: zoom, in: context)
                continue
            }
            #endif
            let frame = annotation.selectionFrame
            context.saveGState()
            context.translateBy(x: frame.midX, y: frame.midY)
            context.rotate(by: annotation.akTilt)
            context.translateBy(x: -frame.midX, y: -frame.midY)
            #if os(iOS)
            TouchAnnotation.frame(_outer(annotation, zoom: zoom), handles: annotation.handles, zoom: zoom, in: context)
            #else
            FrameHandle.draw(around: frame, zoom: zoom, in: context, handles: annotation.handles)
            #endif
            let counting = if case .handle(annotation, .count) = gesture { true } else { false }
            AKShapeHandles.adorn(annotation, alone: selection.count == 1, counting: counting, zoom: zoom, in: context)
            context.restoreGState()
            if let line = annotation.line, annotation.subtype == "Line" {
                for end in [line.start, line.end] {
                    #if os(iOS)
                    TouchAnnotation.knob(at: end, square: false, zoom: zoom, in: context)
                    #else
                    FrameHandle.draw(
                        around: CGRect(origin: end, size: .zero),
                        zoom: zoom,
                        in: context,
                        handles: [.minXMinY],
                        outline: false
                    )
                    #endif
                }
            }
        }
    }

    func hides(_ annotation: Annot) -> Bool {
        shapeTexts.editing == annotation
    }

    func menu(for hit: PageHit, editor: DocumentEditor) -> [MenuNode] {
        endEditing()
        let target = Self.target(at: hit)
        if let target, !selection.contains(target) { select(target, on: hit.index, editor: editor) }
        let grouped = selection.count > 1 && hit.index == selectedIndex
            && selection.reduce(CGRect.null) { $0.union($1.rect) }.contains(hit.point)
        if target != nil || grouped {
            return ContextMenu.annotations(selection, editor: editor)
        }
        deselect(editor: editor)
        if !text.contains(hit) {
            if isOnText(hit, editor: editor) { text.selectWord(hit, editor: editor) } else { text.deactivate(editor: editor) }
        }
        if let selection = text.selection { return ContextMenu.text(selection, editor: editor) }
        return ContextMenu.page(hit, editor: editor)
    }

    func can(_ command: PageCommand, editor: DocumentEditor) -> Bool {
        switch command {
        case .copy, .cut: AnnotationClipboard.canCopy(selection)
        case .paste: AnnotationClipboard.canPaste()
        case .delete, .duplicate: !selection.isEmpty
        case .selectAll: true
        case .pasteAndMatchStyle: false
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
        case .duplicate:
            duplicate(editor: editor)
        case .selectAll:
            let all = editor.doc.page(at: selectedIndex)?.annots.filter(\.isManaged) ?? []
            if !selection.isEmpty, !all.isEmpty {
                select(all, on: selectedIndex, editor: editor)
            } else {
                text.selectAll(editor: editor)
            }
        case .pasteAndMatchStyle:
            break
        }
    }
}
