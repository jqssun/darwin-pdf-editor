import AppKit
import PDFKit

@MainActor
final class PenTool: AnnotatingTool {
    private struct Last {
        let annotation: PDFAnnotation
        let end: TimeInterval
        let params: ToolParams
    }

    static let joinWindow: TimeInterval = 2.5

    private let settings: AnnotateSettings
    private var points: [CGPoint] = []
    private var page: PDFPage?
    private var start: TimeInterval = 0
    private var last: Last?

    init(settings: AnnotateSettings) {
        self.settings = settings
    }

    var button: AnnotateTool {
        .pen
    }

    var params: ToolKind? {
        .pen
    }

    var cursor: NSCursor {
        .crosshair
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        page = hit.page
        start = hit.event.timestamp
        points = [hit.point]
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {
        guard hit.page === page, let previous = points.last,
              hypot(hit.point.x - previous.x, hit.point.y - previous.y) > 0.5 / hit.zoom else { return }
        points.append(hit.point)
        editor.redraw(page: hit.index)
    }

    func end(_ hit: PageHit, editor: DocumentEditor) {
        guard let page, !points.isEmpty else { return }
        if hit.page === page, hit.point != points.last {
            points.append(hit.point)
        }
        let stroke = points
        let params = settings[.pen]
        let index = editor.document.index(for: page)
        points = []
        self.page = nil
        let annotation: PDFAnnotation
        if let last, last.annotation.page === page, last.params.color == params.color, last.params.width == params.width,
           start - last.end < Self.joinWindow
        {
            annotation = last.annotation
            let before = AnnotationShape(annotation)
            annotation.setStrokes(annotation.strokes + [stroke])
            let after = AnnotationShape(annotation)
            editor.perform(
                ToolKind.pen.name,
                on: index,
                change: { _ in after.restore(annotation) },
                revert: { _ in before.restore(annotation) }
            )
        } else {
            annotation = StyledAnnotation(.ink, bounds: .zero, author: settings.author)
            annotation.stroke = params.color
            annotation.border = PDFBorder(width: params.width, dash: [])
            annotation.setStrokes([stroke])
            Annotate.add([annotation], to: page, index: index, name: ToolKind.pen.name, editor: editor)
        }
        last = Last(annotation: annotation, end: hit.event.timestamp, params: params)
    }

    func draw(on page: PDFPage, zoom: CGFloat, in context: CGContext) {
        guard page === self.page, let first = points.first else { return }
        let params = settings[.pen]
        context.setStrokeColor(params.color.ns.cgColor)
        context.setLineWidth(params.width)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.addLines(between: points.count == 1 ? [first, first] : points)
        context.strokePath()
    }
}

@MainActor
final class EraserTool: AnnotatingTool {
    private let settings: AnnotateSettings
    private var page: PDFPage?
    private var brush: CGPoint?
    private var radius: CGFloat = 0
    private var touched: [(annotation: PDFAnnotation, before: AnnotationShape)] = []

    init(settings: AnnotateSettings) {
        self.settings = settings
    }

    var button: AnnotateTool {
        .eraser
    }

    var params: ToolKind? {
        .eraser
    }

    var cursor: NSCursor {
        .crosshair
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        page = hit.page
        brush = nil
        touched = []
        radius = settings[.eraser].radius / hit.zoom
        _erase(to: hit.point, editor: editor, index: hit.index)
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {
        guard hit.page === page else { return }
        _erase(to: hit.point, editor: editor, index: hit.index)
    }

    func end(_ hit: PageHit, editor: DocumentEditor) {
        guard let page else { return }
        if hit.page === page {
            _erase(to: hit.point, editor: editor, index: hit.index)
        }
        let changes = touched.map { ($0.annotation, $0.before, $0.annotation.page == nil ? nil : AnnotationShape($0.annotation)) }
        self.page = nil
        brush = nil
        touched = []
        guard !changes.isEmpty else { return }
        editor.perform(ToolKind.eraser.name, on: editor.document.index(for: page), change: { _ in
            for (annotation, _, after) in changes {
                if let after { after.restore(annotation) } else { page.removeAnnotation(annotation) }
            }
        }, revert: { _ in
            for (annotation, before, after) in changes {
                if after == nil { page.addAnnotation(annotation) }
                before.restore(annotation)
            }
        })
    }

    func draw(on page: PDFPage, zoom: CGFloat, in context: CGContext) {
        guard page === self.page, let brush else { return }
        context.setStrokeColor(NSColor.secondaryLabelColor.cgColor)
        context.setLineWidth(1 / zoom)
        context.strokeEllipse(in: CGRect(x: brush.x - radius, y: brush.y - radius, width: radius * 2, height: radius * 2))
    }

    private func _erase(to point: CGPoint, editor: DocumentEditor, index: Int) {
        guard let page else { return }
        let from = brush ?? point
        let steps = max(1, Int(ceil(hypot(point.x - from.x, point.y - from.y) / (radius / 2))))
        let centers = (1 ... steps).map { step in
            let t = CGFloat(step) / CGFloat(steps)
            return CGPoint(x: from.x + (point.x - from.x) * t, y: from.y + (point.y - from.y) * t)
        }
        brush = point
        for annotation in page.annotations where Self.erasable(annotation) {
            let strokes = annotation.strokes
            guard centers.contains(where: { Geometry.hits(strokes, at: $0, radius: radius) }) else { continue }
            if !touched.contains(where: { $0.annotation === annotation }) {
                touched.append((annotation, AnnotationShape(annotation)))
            }
            let left = centers.reduce(strokes) { Geometry.cut($0, at: $1, radius: radius) }
            if left.isEmpty {
                page.removeAnnotation(annotation)
            } else {
                annotation.setStrokes(left)
            }
        }
        editor.redraw(page: index)
    }

    static func erasable(_ annotation: PDFAnnotation) -> Bool {
        annotation.type == "Ink" && annotation.value(forAnnotationKey: .signType) == nil
    }
}

extension PDFBorder {
    convenience init(width: Double, dash: [CGFloat]) {
        self.init()
        lineWidth = width
        if !dash.isEmpty {
            style = .dashed
            dashPattern = dash.map { NSNumber(value: Double($0)) }
        }
    }
}
