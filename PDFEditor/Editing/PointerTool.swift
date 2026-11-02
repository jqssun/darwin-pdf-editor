import AppKit
import PDFKit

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

    func draw(on page: PDFPage, zoom: CGFloat, in context: CGContext) {
        pointer.draw(on: page, zoom: zoom, in: context)
    }
}

@MainActor
final class PointerTool: PageTool {
    private enum Gesture {
        case frame(FrameDrag)
        case marquee(CGPoint, PDFPage)
        case text
        case link(PDFAnnotation)
    }

    let text: TextSelectTool
    private lazy var notes = NoteTool(settings: .shared)
    private(set) var selection: [PDFAnnotation] = []
    private(set) var selectedIndex = 0
    private var gesture: Gesture?
    private var original: [AnnotationShape] = []
    private var marquee: (rect: CGRect, page: PDFPage)?

    init(text: TextSelectTool) {
        self.text = text
    }

    var selected: PDFAnnotation? {
        selection.count == 1 ? selection.first : nil
    }

    var cursor: NSCursor {
        .iBeam
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        if notes.finish(hit) { return }
        if let selected, selected.page == hit.page, selected.isResizable, let handle = FrameHandle.at(
            hit.point,
            around: selected.bounds,
            zoom: hit.zoom
        ) {
            _grab(FrameDrag(selected.bounds, start: hit.point, handle: handle))
            return
        }
        if editor.formFiller.handle(hit, editor: editor) {
            gesture = nil
            return
        }
        if let annotation = _annotation(at: hit) {
            if annotation.type == "Link" {
                gesture = .link(annotation)
                return
            }
            if annotation.type == "Text", hit.event.clickCount == 2 {
                gesture = nil
                // nothing selected while editing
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
            _grab(FrameDrag(annotation.bounds, start: hit.point))
            return
        }
        if !hit.event.modifierFlags.contains(.command) {
            deselect(editor: editor)
        }
        if _onText(hit) {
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
            let dx = hit.point.x - drag.start.x, dy = hit.point.y - drag.start.y
            for (annotation, shape) in zip(selection, original) {
                shape.apply(to: annotation, bounds: drag.handle == nil ? shape.bounds.offsetBy(dx: dx, dy: dy) : drag.frame(at: hit.point))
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
        }
        switch gesture {
        case .text:
            text.end(hit, editor: editor)
        case let .frame(drag):
            guard selection.map(\.bounds) != original.map(\.bounds) else { return }
            editor.reshape(selection, on: selectedIndex, name: drag.name, from: original)
            if drag.handle != nil, let selected {
                ImageStamps.shared.remember(selected)
            }
        case .marquee:
            guard let (rect, page) = marquee else { return }
            marquee = nil
            let index = editor.document.index(for: page)
            let picked = page.annotations.filter { Self.selectable($0) && $0.bounds.intersects(rect) }
            let base = hit.event.modifierFlags.contains(.command) && index == selectedIndex ? selection : []
            _set(base.filter { !picked.contains($0) } + picked.filter { !base.contains($0) }, on: index, editor: editor)
        case let .link(annotation):
            editor.follow(annotation)
        case nil:
            break
        }
    }

    func command(_ selector: Selector, editor: DocumentEditor) -> Bool {
        guard !selection.isEmpty else { return false }
        if let step = Self._nudges[selector] {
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

    private static let _nudges: [Selector: CGVector] = [
        #selector(NSResponder.moveLeft(_:)): CGVector(dx: -1, dy: 0),
        #selector(NSResponder.moveRight(_:)): CGVector(dx: 1, dy: 0),
        #selector(NSResponder.moveDown(_:)): CGVector(dx: 0, dy: -1),
        #selector(NSResponder.moveUp(_:)): CGVector(dx: 0, dy: 1),
        #selector(NSResponder.moveLeftAndModifySelection(_:)): CGVector(dx: -10, dy: 0),
        #selector(NSResponder.moveRightAndModifySelection(_:)): CGVector(dx: 10, dy: 0),
        #selector(NSResponder.moveDownAndModifySelection(_:)): CGVector(dx: 0, dy: -10),
        #selector(NSResponder.moveUpAndModifySelection(_:)): CGVector(dx: 0, dy: 10)
    ]

    func menu(for hit: PageHit, editor: DocumentEditor) -> NSMenu? {
        notes.field?.commit()
        if let annotation = _annotation(at: hit), annotation.type != "Link", !selection.contains(annotation) {
            select(annotation, on: hit.index, editor: editor)
        }
        return Arrange.menu(for: selection, editor: editor)
    }

    func deactivate(editor: DocumentEditor) {
        deselect(editor: editor)
        text.deactivate(editor: editor)
        notes.deactivate(editor: editor)
    }

    func draw(on page: PDFPage, zoom: CGFloat, in context: CGContext) {
        text.draw(on: page, zoom: zoom, in: context)
        if let marquee, marquee.page == page {
            context.setFillColor(NSColor.controlAccentColor.withAlphaComponent(0.15).cgColor)
            context.fill(marquee.rect)
            context.setStrokeColor(NSColor.controlAccentColor.cgColor)
            context.setLineWidth(1 / zoom)
            context.stroke(marquee.rect)
        }
        for annotation in selection where annotation.page == page {
            FrameHandle.draw(around: annotation.bounds, zoom: zoom, in: context, handles: selection.count == 1 && annotation.isResizable)
        }
    }

    func select(_ annotation: PDFAnnotation, on index: Int, editor: DocumentEditor) {
        _set([annotation], on: index, editor: editor)
    }

    func deselect(editor: DocumentEditor) {
        guard !selection.isEmpty else { return }
        _set([], on: selectedIndex, editor: editor)
    }

    func delete(editor: DocumentEditor) {
        guard let page = selection.first?.page else { return }
        let removed = selection
        deselect(editor: editor)
        editor.remove(removed, from: page, name: String(localized: "Delete"))
    }

    static func selectable(_ annotation: PDFAnnotation) -> Bool {
        annotation.shouldDisplay && annotation.isEditable
    }

    private func _set(_ annotations: [PDFAnnotation], on index: Int, editor: DocumentEditor) {
        let previous = selectedIndex
        selection = annotations
        selectedIndex = index
        editor.objectWillChange.send()
        editor.redraw(page: previous)
        editor.redraw(page: index)
    }

    private func _toggle(_ annotation: PDFAnnotation, on index: Int, editor: DocumentEditor) {
        guard index == selectedIndex else { return select(annotation, on: index, editor: editor) }
        _set(selection.contains(annotation) ? selection.filter { $0 !== annotation } : selection + [annotation], on: index, editor: editor)
    }

    private func _grab(_ drag: FrameDrag) {
        original = selection.map(AnnotationShape.init)
        gesture = .frame(drag)
    }

    private func _nudge(by step: CGVector, editor: DocumentEditor) {
        editor.reshape(selection, on: selectedIndex, name: String(localized: "Move")) {
            for annotation in selection {
                let shape = AnnotationShape(annotation)
                shape.apply(to: annotation, bounds: shape.bounds.offsetBy(dx: step.dx, dy: step.dy))
            }
        }
    }

    private func _annotation(at hit: PageHit) -> PDFAnnotation? {
        hit.annotation { !["Popup", "Widget"].contains($0.type ?? "") }
    }

    private func _onText(_ hit: PageHit) -> Bool {
        // rect selection unless pressed on text line
        guard hit.event.clickCount == 1 else { return true }
        guard let line = hit.page.selectionForLine(at: hit.point), line.string?.isEmpty == false else { return false }
        return line.bounds(for: hit.page).insetBy(dx: -2, dy: -2).contains(hit.point)
    }
}

struct AnnotationShape {
    let bounds: CGRect
    let paths: [NSBezierPath]
    let start: CGPoint
    let end: CGPoint
    let widths: NSArray?
    let vertices: [CGPoint]
    let rotation: Int
    let popup: CGRect?

    init(_ annotation: PDFAnnotation) {
        rotation = annotation.rotation
        popup = annotation.popup?.bounds
        bounds = annotation.bounds
        paths = (annotation.paths ?? []).compactMap { $0.copy() as? NSBezierPath }
        start = annotation.startPoint
        end = annotation.endPoint
        widths = annotation.value(forAnnotationKey: .widths) as? NSArray
        vertices = annotation.vertices
    }

    func apply(to annotation: PDFAnnotation, bounds next: CGRect) {
        let sx = bounds.width > 0 ? next.width / bounds.width : 1
        let sy = bounds.height > 0 ? next.height / bounds.height : 1
        if !vertices.isEmpty {
            annotation.vertices = _vertices(in: next)
        }
        annotation.bounds = next
        if let popup {
            annotation.popup?.bounds = popup.offsetBy(dx: next.minX - bounds.minX, dy: next.maxY - bounds.maxY)
        }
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
        if annotation.rotation != rotation { annotation.rotation = rotation }
        apply(to: annotation, bounds: bounds)
        guard annotation.value(forAnnotationKey: .widths) as? NSArray != widths else { return }
        if let widths {
            annotation.setValue(widths, forAnnotationKey: .widths)
        } else {
            annotation.removeValue(forAnnotationKey: .widths)
        }
    }

    /// only vertex box scales
    private func _vertices(in next: CGRect) -> [CGPoint] {
        let box = CGRect(bounding: vertices)
        let fx = box.width > 0 ? max(next.width - bounds.width + box.width, 0) / box.width : 1
        let fy = box.height > 0 ? max(next.height - bounds.height + box.height, 0) / box.height : 1
        let origin = CGPoint(x: next.minX + box.minX - bounds.minX, y: next.minY + box.minY - bounds.minY)
        return vertices.map { CGPoint(x: origin.x + ($0.x - box.minX) * fx, y: origin.y + ($0.y - box.minY) * fy) }
    }
}

extension PDFAnnotation {
    var isEditable: Bool {
        !["Popup", "Widget", "Link"].contains(type ?? "")
    }

    var isResizable: Bool {
        !["Text", "FileAttachment", "Sound"].contains(type ?? "")
    }
}
