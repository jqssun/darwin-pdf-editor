import AppKit
import PDFKit

@MainActor
final class PointerTool: PageTool {
    private enum Gesture {
        case frame(FrameDrag)
        case text
        case link(PDFAnnotation)
    }

    let text: TextSelectTool
    private(set) var selected: PDFAnnotation?
    private var selectedIndex = 0
    private var gesture: Gesture?
    private var original: AnnotationShape?

    init(text: TextSelectTool) {
        self.text = text
    }

    var cursor: NSCursor {
        .iBeam
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        if let selected, selected.page == hit.page, let handle = FrameHandle.at(hit.point, around: selected.bounds, zoom: hit.zoom) {
            original = AnnotationShape(selected)
            gesture = .frame(FrameDrag(selected.bounds, start: hit.point, handle: handle))
            return
        }
        if editor.formFiller?.handle(hit, editor: editor) == true {
            gesture = nil
            return
        }
        if let annotation = _annotation(at: hit) {
            if annotation.type == "Link" {
                gesture = .link(annotation)
                return
            }
            select(annotation, on: hit.index, editor: editor)
            original = AnnotationShape(annotation)
            gesture = .frame(FrameDrag(annotation.bounds, start: hit.point))
            return
        }
        deselect(editor: editor)
        gesture = .text
        text.begin(hit, editor: editor)
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {
        guard let gesture else { return }
        switch gesture {
        case .text:
            text.drag(hit, editor: editor)
        case let .frame(drag):
            guard let selected, let original else { return }
            original.apply(to: selected, bounds: drag.frame(at: hit.point))
            editor.redraw(page: selectedIndex)
        case .link:
            break
        }
    }

    func end(_ hit: PageHit, editor: DocumentEditor) {
        defer {
            gesture = nil
            original = nil
        }
        switch gesture {
        case .text:
            text.end(hit, editor: editor)
        case let .frame(drag):
            guard let selected, let original else { return }
            let final = AnnotationShape(selected)
            guard final.bounds != original.bounds else { return }
            editor.perform(
                drag.name,
                on: selectedIndex,
                change: { _ in final.restore(selected) },
                revert: { _ in original.restore(selected) }
            )
        case let .link(annotation):
            editor.follow(annotation)
        case nil:
            break
        }
    }

    func key(_ event: NSEvent, editor: DocumentEditor) -> Bool {
        guard let selected, let page = selected.page else { return false }
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        switch event.keyCode {
        case 51, 117:
            let index = selectedIndex
            deselect(editor: editor)
            editor.perform(
                String(localized: "Delete"),
                on: index,
                change: { _ in page.removeAnnotation(selected) },
                revert: { _ in page.addAnnotation(selected) }
            )
        case 53:
            deselect(editor: editor)
        case 123: _nudge(dx: -step, dy: 0, editor: editor)
        case 124: _nudge(dx: step, dy: 0, editor: editor)
        case 125: _nudge(dx: 0, dy: -step, editor: editor)
        case 126: _nudge(dx: 0, dy: step, editor: editor)
        default:
            return false
        }
        return true
    }

    func deactivate(editor: DocumentEditor) {
        deselect(editor: editor)
        text.deactivate(editor: editor)
    }

    func draw(on page: PDFPage, zoom: CGFloat, in context: CGContext) {
        text.draw(on: page, zoom: zoom, in: context)
        guard let selected, selected.page == page else { return }
        FrameHandle.draw(around: selected.bounds, zoom: zoom, in: context)
    }

    func select(_ annotation: PDFAnnotation, on index: Int, editor: DocumentEditor) {
        let previous = selectedIndex
        selected = annotation
        selectedIndex = index
        editor.redraw(page: previous)
        editor.redraw(page: index)
    }

    func deselect(editor: DocumentEditor) {
        guard selected != nil else { return }
        selected = nil
        editor.redraw(page: selectedIndex)
    }

    private func _nudge(dx: CGFloat, dy: CGFloat, editor: DocumentEditor) {
        guard let selected else { return }
        let before = AnnotationShape(selected)
        before.apply(to: selected, bounds: selected.bounds.offsetBy(dx: dx, dy: dy))
        let after = AnnotationShape(selected)
        editor.perform(
            String(localized: "Move"),
            on: selectedIndex,
            change: { _ in after.restore(selected) },
            revert: { _ in before.restore(selected) }
        )
    }

    private func _annotation(at hit: PageHit) -> PDFAnnotation? {
        let slack = 4 / hit.zoom
        return hit.page.annotations.reversed().first { annotation in
            annotation.shouldDisplay && !["Popup", "Widget"].contains(annotation.type ?? "")
                && annotation.bounds.insetBy(dx: -slack, dy: -slack).contains(hit.point)
        }
    }
}

struct AnnotationShape {
    let bounds: CGRect
    let paths: [NSBezierPath]
    let start: CGPoint
    let end: CGPoint

    init(_ annotation: PDFAnnotation) {
        bounds = annotation.bounds
        paths = (annotation.paths ?? []).compactMap { $0.copy() as? NSBezierPath }
        start = annotation.startPoint
        end = annotation.endPoint
    }

    func apply(to annotation: PDFAnnotation, bounds next: CGRect) {
        let sx = bounds.width > 0 ? next.width / bounds.width : 1
        let sy = bounds.height > 0 ? next.height / bounds.height : 1
        annotation.bounds = next
        if !paths.isEmpty {
            for path in annotation.paths ?? [] {
                annotation.remove(path)
            }
            for path in paths {
                guard let scaled = path.copy() as? NSBezierPath else { continue }
                scaled.transform(using: AffineTransform(scaleByX: sx, byY: sy))
                annotation.add(scaled)
            }
        }
        if annotation.type == "Line" {
            annotation.startPoint = CGPoint(x: start.x * sx, y: start.y * sy)
            annotation.endPoint = CGPoint(x: end.x * sx, y: end.y * sy)
        }
    }

    func restore(_ annotation: PDFAnnotation) {
        apply(to: annotation, bounds: bounds)
    }
}
