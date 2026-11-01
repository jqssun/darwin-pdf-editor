import AppKit
import PDFKit

@MainActor
final class ShapeTool: AnnotatingTool {
    static let defaultSize: CGFloat = 72

    let kind: ShapeKind
    private let settings: AnnotateSettings
    private var page: PDFPage?
    private var start = CGPoint.zero
    private var current = CGPoint.zero

    init(_ kind: ShapeKind, settings: AnnotateSettings) {
        self.kind = kind
        self.settings = settings
    }

    var button: AnnotateTool {
        .shapes
    }

    var params: ToolKind? {
        kind.params
    }

    var cursor: NSCursor {
        .crosshair
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        page = hit.page
        start = hit.point
        current = hit.point
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {
        guard hit.page === page else { return }
        current = _constrain(hit.point, shift: hit.event.modifierFlags.contains(.shift))
        editor.redraw(page: hit.index)
    }

    func end(_ hit: PageHit, editor: DocumentEditor) {
        guard let page else { return }
        if hit.page === page {
            current = _constrain(hit.point, shift: hit.event.modifierFlags.contains(.shift))
        }
        self.page = nil
        var (a, b) = (start, current)
        if hypot(b.x - a.x, b.y - a.y) < 2 / hit.zoom {
            let half = Self.defaultSize / 2
            (a, b) = kind.isLine ? (CGPoint(x: a.x - half, y: a.y), CGPoint(x: a.x + half, y: a.y)) : (
                CGPoint(x: a.x - half, y: a.y - half),
                CGPoint(x: a.x + half, y: a.y + half)
            )
        }
        let annotation = make(from: a, to: b, params: settings[kind.params], author: settings.author)
        Annotate.add([annotation], to: page, index: editor.document.index(for: page), name: kind.params.name, editor: editor)
    }

    func draw(on page: PDFPage, zoom: CGFloat, in context: CGContext) {
        guard page === self.page, start != current else { return }
        let params = settings[kind.params]
        context.setStrokeColor(params.color.ns.cgColor)
        context.setLineWidth(params.width)
        context.setLineDash(phase: 0, lengths: params.border.dash)
        context.setAlpha(params.opacity)
        let rect = Geometry.box([start, current])
        switch kind {
        case .rect:
            context.setFillColor(params.fill.ns.cgColor)
            context.fill(rect)
            context.stroke(rect)
        case .ellipse:
            context.setFillColor(params.fill.ns.cgColor)
            context.fillEllipse(in: rect)
            context.strokeEllipse(in: rect)
        case .line, .arrow, .doubleArrow:
            context.strokeLineSegments(between: [start, current])
        }
    }

    func make(from a: CGPoint, to b: CGPoint, params: ToolParams, author: String) -> PDFAnnotation {
        let border = PDFBorder(width: params.width, dash: params.border.dash)
        guard kind.isLine else {
            let annotation = StyledAnnotation(kind == .rect ? .square : .circle, bounds: Geometry.box([a, b]), author: author)
            annotation.stroke = params.color
            annotation.fill = params.fill
            annotation.border = border
            annotation.opacity = params.opacity
            return annotation
        }
        let pad = params.width * 4 + 2
        let box = Geometry.box([a, b]).insetBy(dx: -pad, dy: -pad)
        let annotation = StyledAnnotation(.line, bounds: box, author: author)
        annotation.startPoint = CGPoint(x: a.x - box.minX, y: a.y - box.minY)
        annotation.endPoint = CGPoint(x: b.x - box.minX, y: b.y - box.minY)
        annotation.startLineStyle = kind == .doubleArrow ? .openArrow : .none
        annotation.endLineStyle = kind == .line ? .none : .openArrow
        annotation.stroke = params.color
        annotation.border = border
        if kind == .line {
            annotation.opacity = params.opacity
        }
        return annotation
    }

    private func _constrain(_ point: CGPoint, shift: Bool) -> CGPoint {
        guard shift else { return point }
        let dx = point.x - start.x, dy = point.y - start.y
        if kind.isLine {
            let angle = (atan2(dy, dx) / (.pi / 4)).rounded() * (.pi / 4)
            let length = hypot(dx, dy)
            return CGPoint(x: start.x + length * cos(angle), y: start.y + length * sin(angle))
        }
        let side = max(abs(dx), abs(dy))
        return CGPoint(x: start.x + (dx < 0 ? -side : side), y: start.y + (dy < 0 ? -side : side))
    }
}

extension ShapeKind {
    var isLine: Bool {
        [.line, .arrow, .doubleArrow].contains(self)
    }
}
