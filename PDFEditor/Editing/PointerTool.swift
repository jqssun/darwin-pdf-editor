import CoreGraphics

@MainActor
final class PointerTool: PageTool {
    private enum Gesture {
        case frame(FrameDrag, sources: [Annot]?)
        case resize(Annot, FrameDrag)
        case end(Annot, atStart: Bool)
        case handle(Annot, AKShapeHandle)
        case text
        case link(LinkTarget, from: PageHit)
        case button
        case note(Annot, start: CGPoint, origin: CGRect)
    }

    private enum Grip {
        case frame(FrameHandle)
        case end(atStart: Bool)
        case handle(AKShapeHandle)
    }

    private static let slop: CGFloat = 3

    let text: TextSelectTool
    private lazy var notes = NoteTool(settings: .shared)
    private lazy var texts = TextBoxTool(settings: .shared)
    private lazy var shapeTexts = AKShapeTextTool(settings: .shared)
    private(set) var selection: [Annot] = []
    private(set) var selectedIndex = 0
    var chrome = SelectionChrome()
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

    var typing: TextBoxTool? {
        texts.field == nil ? nil : texts
    }

    var cursor: Cursor {
        .arrow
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
            return editor.host?.cursor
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
        if let found = _target(hit, editor: editor) { return found.annot.isFrozen ? .arrow : .openHand }
        return _area(hit, editor: editor)
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        _reset(editor)
        switch hit.event.clickCount {
        case 2 where editor.mode != .forms:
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
            guard live || _editable(editor) else {
                self.gesture = nil
                return
            }
            let point = editor.host?.point(of: hit.event, on: selectedIndex) ?? hit.point
            guides?.rerun = { [weak self] in self?.drag(hit, editor: editor) }
            _live(editor)
            _move(original, by: _step(from: drag.start, to: point, event: hit.event, zoom: hit.zoom, editor: editor))
            editor.redraw(page: selectedIndex)
        case let .resize(annotation, drag):
            guard let shape = original.first, live || _editable(editor) else {
                self.gesture = nil
                return
            }
            let point = chrome.grip(shape.local(editor.host?.point(of: hit.event, on: selectedIndex) ?? hit.point), drag: drag)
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
        case let .link(target, start):
            guard hit.index != start.index || start.point.distance(to: hit.point) * hit.zoom > Self.slop else { return }
            self.gesture = .text
            target.page.index.map { editor.preview(page: $0) }
            text.begin(start, editor: editor)
            text.drag(hit, editor: editor)
        case .button:
            editor.formFiller.track(hit)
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
        case let .link(target, _):
            target.page.index.map { editor.preview(page: $0) }
            target.follow(editor: editor)
        case .button:
            editor.formFiller.release(editor: editor)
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
        guard !_resize(hit), let annotation = _holding(hit) ?? target else { return }
        if !selection.contains(annotation) { select(annotation, on: hit.index, editor: editor) }
        _grab(annotation, at: hit, sources: nil, editor: editor)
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
        selection = annotations.filter { _fits($0, editor) }
        selectedIndex = index
        editor.objectWillChange.send()
        editor.preview(page: previous)
        editor.preview(page: index)
    }

    func deselect(editor: DocumentEditor) {
        guard !selection.isEmpty else { return }
        select([], on: selectedIndex, editor: editor)
    }

    func delete(editor: DocumentEditor, name: String = String(localized: "Delete")) {
        guard !selection.isEmpty, _editable(editor, then: { [weak self] in self?.delete(editor: editor, name: name) }) else { return }
        let removed = selection
        deselect(editor: editor)
        editor.remove(removed, name: name)
    }

    func duplicate(editor: DocumentEditor) {
        guard _duplicable else { return }
        _duplicate(nudge: 10 / (editor.host?.fitWidthZoom ?? 1), editor: editor)
    }

    func prune(editor: DocumentEditor) {
        let kept = selection.filter { $0.page != nil && _fits($0, editor) }
        if kept.count < selection.count { select(kept, on: selectedIndex, editor: editor) }
    }

    static func selectable(_ annotation: Annot) -> Bool {
        annotation.isVisible && annotation.isEditable
    }

    private func _fits(_ annotation: Annot, _ editor: DocumentEditor) -> Bool {
        annotation.isWidget == (editor.mode == .forms)
    }

    private func _manages(_ annotation: Annot, _ editor: DocumentEditor) -> Bool {
        editor.mode == .forms ? annotation.isWidget && annotation.isVisible : annotation.isManaged
    }

    private func _target(_ hit: PageHit, editor: DocumentEditor) -> (annot: Annot, onText: Bool)? {
        guard editor.mode == .forms else { return AnnotationHit.shape(at: hit) }
        return hit.annotation(where: \.isWidget).map { ($0, false) }
    }

    private var _duplicable: Bool {
        !selection.isEmpty && !selection.contains(where: \.isWidget)
    }

    private func _editable(_ editor: DocumentEditor, then retry: (@MainActor () -> Void)? = nil) -> Bool {
        guard editor.mode == .forms else { return true }
        guard !selection.contains(where: \.isFrozen) else {
            Platform.beep()
            return false
        }
        return editor.session(FormsSession.self).permits(then: retry)
    }

    private func _reset(_ editor: DocumentEditor) {
        endEditing()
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
        selection.last { $0.page == hit.page && chrome.outer($0, zoom: hit.zoom).contains($0.akLocal(hit.point)) }
    }

    private func _grab(_ annotation: Annot, at hit: PageHit, sources: [Annot]?, editor: DocumentEditor) {
        original = selection.map(AnnotationShape.init)
        gesture = .frame(FrameDrag(annotation.rect, start: hit.point), sources: sources)
        guides = editor.host.flatMap { AlignmentGuides(selection, on: hit.page, index: hit.index, host: $0) { _manages($0, editor) } }
    }

    private func _press(_ hit: PageHit, editor: DocumentEditor) -> Bool {
        if _resize(hit) { return true }
        guard var found = _target(hit, editor: editor) else { return false }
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
            if flags.contains(.option), _duplicable {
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
            gesture = .link(link, from: hit)
            editor.preview(page: hit.index)
            return
        }
        if let annotation = top, editor.mode != .forms {
            switch annotation.subtype {
            case "Text" where annotation.popup != nil:
                gesture = .note(annotation, start: hit.point, origin: annotation.rect)
                return
            case "Widget" where annotation.isActive:
                text.deactivate(editor: editor)
                if annotation.field.kind == .push {
                    editor.formFiller.press(annotation, editor: editor)
                    gesture = .button
                } else {
                    editor.formFiller.explain(annotation, editor: editor)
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
        editor.preview(page: selectedIndex)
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
        guard _editable(editor, then: { [weak self] in self?._nudge(by: step, editor: editor) }) else { return }
        editor.perform(String(localized: "Move")) { _move(selection.map(AnnotationShape.init), by: step) }
    }

    private func _move(_ shapes: [AnnotationShape], by step: CGVector) {
        for (annotation, shape) in zip(selection, shapes) {
            shape.apply(to: annotation, bounds: shape.bounds.offsetBy(dx: step.dx, dy: step.dy))
        }
    }

    private func _grip(at hit: PageHit) -> (Annot, Grip)? {
        guard hit.page.cropBox.contains(hit.point) else { return nil }
        let reach = chrome.reach / hit.zoom
        let pad = reach + chrome.outset / hit.zoom
        for annotation in hit.page.annots.reversed() where selection.contains(annotation)
            && annotation.rect.insetBy(dx: -pad, dy: -pad).contains(hit.point)
        {
            if annotation.subtype == "Line", let line = annotation.line {
                for (end, atStart) in [(line.start, true), (line.end, false)] where end.distance(to: hit.point) <= reach {
                    return (annotation, .end(atStart: atStart))
                }
            }
            let frame = chrome.outer(annotation, zoom: hit.zoom)
            let point = annotation.akLocal(hit.point)
            if let handle = annotation.akHandle(at: point, zoom: hit.zoom, alone: selection.count == 1) {
                return (annotation, .handle(handle))
            }
            if let handle = annotation.handles.first(where: { chrome.grips($0, on: frame, at: point, zoom: hit.zoom, reach: reach) }) {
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
        let outside = editor.mode != .forms
        let push = outside && top.map { $0.isActive && $0.field.kind == .push } == true
        if _link(at: hit, top: top, editor: editor) != nil || push { return .pointingHand }
        if outside, top?.subtype == "Text" { return hit.event.isPressed ? .closedHand : .openHand }
        if hit.event.modifierFlags.contains(.option) { return .crosshair }
        return isOnText(hit, editor: editor) ? .iBeam : .arrow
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
        if let step = key.nudge {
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
        guard case let .link(link, _) = gesture, link.page == page, ["I", nil].contains(link.mode) else { return }
        context.setFillColor(PlatformColor.selectedTextBackground.light)
        context.addPath(link.highlight)
        context.fillPath()
    }

    func draws(_ layer: ToolLayer, on page: Page) -> Bool {
        let link: LinkTarget? = if case let .link(link, _) = gesture, link.page == page { link } else { nil }
        switch layer {
        case .under: return false
        case .marks: return text.draws(.marks, on: page) || link.map { ["I", nil].contains($0.mode) } == true
        case .decor: return link?.mode == "O" || guides != nil || shapeTexts.editing?.page == page || selection.contains { $0.page == page }
        }
    }

    func draw(on page: Page, zoom: CGFloat, in context: CGContext) {
        if case let .link(link, _) = gesture, link.page == page, link.mode == "O" {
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
            if chrome.outline(annotation, zoom: zoom, in: context) { continue }
            let frame = annotation.selectionFrame
            context.saveGState()
            context.translateBy(x: frame.midX, y: frame.midY)
            context.rotate(by: annotation.akTilt)
            context.translateBy(x: -frame.midX, y: -frame.midY)
            chrome.frame(chrome.outer(annotation, zoom: zoom), handles: annotation.handles, zoom: zoom, in: context)
            let counting = if case .handle(annotation, .count) = gesture { true } else { false }
            AKShapeHandles.adorn(annotation, alone: selection.count == 1, counting: counting, zoom: zoom, in: context)
            context.restoreGState()
            if let line = annotation.line, annotation.subtype == "Line" {
                for end in [line.start, line.end] {
                    chrome.knob(at: end, zoom: zoom, in: context)
                }
            }
        }
    }

    func hides(_ annotation: Annot) -> Bool {
        shapeTexts.editing == annotation
    }

    func menu(for hit: PageHit, editor: DocumentEditor) -> [MenuNode] {
        endEditing()
        let target = editor.mode == .forms
            ? _target(hit, editor: editor)?.annot
            : hit.annotation { !["Popup", "Widget"].contains($0.subtype) }.flatMap { Self.selectable($0) ? $0 : nil }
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
        case .paste: editor.mode != .forms && AnnotationClipboard.canPaste()
        case .delete: !selection.isEmpty
        case .duplicate: _duplicable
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
            let all = editor.doc.page(at: selectedIndex)?.annots.filter { _manages($0, editor) } ?? []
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
