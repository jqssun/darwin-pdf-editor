import AppKit

@MainActor
protocol PointerBacked: PageTool {
    var pointer: PointerTool { get }
}

extension PointerBacked {
    var cursor: NSCursor {
        pointer.cursor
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

    func command(_ selector: Selector, editor: DocumentEditor) -> Bool {
        pointer.command(selector, editor: editor)
    }

    func deactivate(editor: DocumentEditor) {
        pointer.deactivate(editor: editor)
    }

    func draw(on page: Page, zoom: CGFloat, in context: CGContext) {
        pointer.draw(on: page, zoom: zoom, in: context)
    }
}

@MainActor
final class PointerTool: PageTool {
    private enum Gesture {
        case frame(FrameDrag)
        case marquee(CGPoint, Page)
        case text
        case link(Annot)
    }

    let text: TextSelectTool
    private lazy var notes = NoteTool(settings: .shared)
    private lazy var texts = TextBoxTool(settings: .shared)
    private(set) var selection: [Annot] = []
    private(set) var selectedIndex = 0
    private var gesture: Gesture?
    private var original: [AnnotationShape] = []
    private var live = false
    private var marquee: (rect: CGRect, page: Page)?

    init(text: TextSelectTool) {
        self.text = text
    }

    var selected: Annot? {
        selection.count == 1 ? selection.first : nil
    }

    var cursor: NSCursor {
        .iBeam
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        if notes.finish(hit) || texts.finish(hit) { return }
        if let selected, selected.page == hit.page, selected.isResizable, let handle = FrameHandle.at(
            hit.point,
            around: selected.rect,
            zoom: hit.zoom
        ) {
            _grab(FrameDrag(selected.rect, start: hit.point, handle: handle))
            return
        }
        if editor.formFiller.handle(hit, editor: editor) {
            gesture = nil
            return
        }
        if let annotation = _annotation(at: hit) {
            if annotation.subtype == "Link" {
                gesture = .link(annotation)
                return
            }
            if annotation.subtype == "Text", hit.event.clickCount == 2 {
                gesture = nil
                deselect(editor: editor)
                notes.open(annotation, at: hit.point, on: hit.page, editor: editor)
                return
            }
            if hit.event.modifierFlags.contains(.command) {
                _toggle(annotation, on: hit.index, editor: editor)
                gesture = nil
                return
            }
            if !selection.contains(annotation) {
                select(annotation, on: hit.index, editor: editor)
            }
            _grab(FrameDrag(annotation.rect, start: hit.point))
            return
        }
        if !hit.event.modifierFlags.contains(.command) {
            deselect(editor: editor)
        }
        if _onText(hit, editor: editor) {
            gesture = .text
            text.begin(hit, editor: editor)
        } else {
            gesture = .marquee(hit.point, hit.page)
        }
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {
        guard let gesture else { return }
        switch gesture {
        case .text:
            text.drag(hit, editor: editor)
        case let .frame(drag):
            if !live {
                editor.begin()
                live = true
            }
            if drag.handle == nil {
                _move(original, by: CGVector(dx: hit.point.x - drag.start.x, dy: hit.point.y - drag.start.y))
            } else if let annotation = selected, let shape = original.first, let crop = annotation.page?.cropBox {
                shape.apply(to: annotation, bounds: drag.frame(at: crop.contains(drag.original) ? hit.point.clamped(in: crop) : hit.point))
            }
            editor.redraw(page: selectedIndex)
        case let .marquee(start, page):
            guard hit.page == page else { return }
            marquee = (CGRect(corners: start, hit.point), page)
            editor.redraw(page: hit.index)
        case .link:
            break
        }
    }

    func end(_ hit: PageHit, editor: DocumentEditor) {
        defer {
            gesture = nil
            original = []
            live = false
        }
        switch gesture {
        case .text:
            text.end(hit, editor: editor)
        case let .frame(drag):
            guard live else { return }
            guard selection.map(\.rect) != original.map(\.bounds) else { return editor.cancel() }
            editor.commit(drag.name)
            if drag.handle != nil, let selected {
                ImageStamps.shared.remember(selected)
            }
        case .marquee:
            guard let (rect, page) = marquee else { return }
            marquee = nil
            guard let index = page.index else { return }
            let picked = page.annots.filter { Self.selectable($0) && $0.rect.intersects(rect) }
            let base = hit.event.modifierFlags.contains(.command) && index == selectedIndex ? selection : []
            select(base.filter { !picked.contains($0) } + picked.filter { !base.contains($0) }, on: index, editor: editor)
        case let .link(annotation):
            editor.follow(annotation)
        case nil:
            break
        }
    }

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

    func menu(for hit: PageHit, editor: DocumentEditor) -> NSMenu? {
        notes.field?.commit()
        texts.field?.commit()
        let target = _annotation(at: hit).flatMap { Self.selectable($0) ? $0 : nil }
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
        case .pasteAndMatchStyle, .duplicate:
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

    func draw(on page: Page, zoom: CGFloat, in context: CGContext) {
        text.draw(on: page, zoom: zoom, in: context)
        if let marquee, marquee.page == page {
            context.setFillColor(NSColor.controlAccentColor.withAlphaComponent(0.15).cgColor)
            context.fill(marquee.rect)
            context.setStrokeColor(NSColor.controlAccentColor.cgColor)
            context.setLineWidth(1 / zoom)
            context.stroke(marquee.rect)
        }
        for annotation in selection where annotation.page == page {
            FrameHandle.draw(
                around: annotation.rect,
                zoom: zoom,
                in: context,
                handles: selection.count == 1 && annotation.isResizable ? FrameHandle.allCases : []
            )
        }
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

    private func _toggle(_ annotation: Annot, on index: Int, editor: DocumentEditor) {
        guard index == selectedIndex else { return select(annotation, on: index, editor: editor) }
        select(selection.contains(annotation) ? selection.filter { $0 != annotation } : selection + [annotation], on: index, editor: editor)
    }

    private func _grab(_ drag: FrameDrag) {
        original = selection.map(AnnotationShape.init)
        gesture = .frame(drag)
    }

    private func _nudge(by step: CGVector, editor: DocumentEditor) {
        editor.perform(String(localized: "Move")) { _move(selection.map(AnnotationShape.init), by: step) }
    }

    private func _move(_ shapes: [AnnotationShape], by step: CGVector) {
        guard let crop = selection.first?.page?.cropBox else { return }
        let union = shapes.reduce(CGRect.null) { $0.union($1.bounds) }
        var moved = union.offsetBy(dx: step.dx, dy: step.dy)
        if moved.width <= crop.width, moved.height <= crop.height {
            moved = moved.clamped(in: crop)
        }
        for (annotation, shape) in zip(selection, shapes) {
            shape.apply(to: annotation, bounds: shape.bounds.offsetBy(dx: moved.minX - union.minX, dy: moved.minY - union.minY))
        }
    }

    private func _annotation(at hit: PageHit) -> Annot? {
        hit.annotation { !["Popup", "Widget"].contains($0.subtype) }
    }

    private func _onText(_ hit: PageHit, editor: DocumentEditor) -> Bool {
        guard hit.event.clickCount == 1 else { return true }
        guard let page = editor.textPage(at: hit.index), let line = page.selectionForLine(at: hit.point),
              line.string?.isEmpty == false else { return false }
        return line.bounds(for: page).insetBy(dx: -2, dy: -2).contains(hit.point)
    }
}

struct AnnotationShape {
    let bounds: CGRect
    let ink: [[CGPoint]]
    let quads: [Quad]
    let line: (start: CGPoint, end: CGPoint)?
    let vertices: [CGPoint]
    let path: [[CGPoint]]
    let callout: [CGPoint]
    let popup: CGRect?

    init(_ annot: Annot) {
        bounds = annot.rect
        ink = annot.ink
        quads = annot.quads
        line = annot.line
        vertices = annot.vertices
        path = annot.path
        callout = annot.callout
        popup = annot.popup?.rect
    }

    @MainActor
    func apply(to annot: Annot, bounds next: CGRect) {
        let map = CGAffineTransform(translationX: -bounds.minX, y: -bounds.minY)
            .concatenating(CGAffineTransform(
                scaleX: bounds.width > 0 ? next.width / bounds.width : 1,
                y: bounds.height > 0 ? next.height / bounds.height : 1
            ))
            .concatenating(CGAffineTransform(translationX: next.minX, y: next.minY))
        annot.rect = next
        if !vertices.isEmpty {
            annot.vertices = _vertices(in: next)
        }
        if !ink.isEmpty {
            annot.ink = ink.map { $0.map { $0.applying(map) } }
        }
        if !path.isEmpty {
            annot.path = path.map { $0.map { $0.applying(map) } }
        }
        if !callout.isEmpty {
            annot.callout = callout.map { $0.applying(map) }
        }
        if !quads.isEmpty {
            annot.quads = quads.map { Quad($0.points.map { $0.applying(map) }) }
        }
        if let line {
            annot.line = (line.start.applying(map), line.end.applying(map))
        }
        if let popup, let window = annot.popup {
            window.rect = popup.offsetBy(dx: next.minX - bounds.minX, dy: next.maxY - bounds.maxY)
        }
        if MeasureArt.isMeasurement(annot) {
            MeasureArt.remeasure(annot)
        }
    }

    private func _vertices(in next: CGRect) -> [CGPoint] {
        let box = CGRect(bounding: vertices)
        let fx = box.width > 0 ? max(next.width - bounds.width + box.width, 0) / box.width : 1
        let fy = box.height > 0 ? max(next.height - bounds.height + box.height, 0) / box.height : 1
        let origin = CGPoint(x: next.minX + box.minX - bounds.minX, y: next.minY + box.minY - bounds.minY)
        return vertices.map { CGPoint(x: origin.x + ($0.x - box.minX) * fx, y: origin.y + ($0.y - box.minY) * fy) }
    }
}

extension Annot {
    var isEditable: Bool {
        !["Popup", "Widget", "Link"].contains(subtype)
    }

    var isResizable: Bool {
        !["Text", "FileAttachment", "Sound"].contains(subtype)
    }
}
