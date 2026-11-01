import AppKit
import PDFKit

@MainActor
final class DistanceTool: PageTool {
    unowned let session: MeasureSession
    private var from: CGPoint?
    private var to: CGPoint?
    private var page: PDFPage?
    private var index = 0

    init(session: MeasureSession) {
        self.session = session
    }

    var cursor: NSCursor {
        .crosshair
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        page = hit.page
        index = hit.index
        from = session.snap(hit.point, from: nil, hit: hit)
        to = from
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {
        guard let from, hit.page == page else { return }
        to = session.snap(hit.point, from: from, hit: hit)
        editor.redraw(page: index)
    }

    func end(_ hit: PageHit, editor: DocumentEditor) {
        drag(hit, editor: editor)
        defer { deactivate(editor: editor) }
        guard let from, let to, let page, MeasureAnnotation.distance(from, to) * hit.zoom >= 25 else { return }
        session.add(DistanceAnnotation(from: from, to: to), on: page, at: index, name: String(localized: "Distance"))
    }

    func draw(on page: PDFPage, zoom: CGFloat, in context: CGContext) {
        guard page == self.page, let from, let to, from != to else { return }
        let caption = session.format.length(MeasureAnnotation.distance(from, to), units: false)
        DistanceAnnotation.preview(from: from, to: to, caption: caption, rotation: page.rotation, in: context)
    }

    func deactivate(editor: DocumentEditor) {
        guard from != nil else { return }
        from = nil
        to = nil
        editor.redraw(page: index)
    }
}

@MainActor
final class PolyTool: PageTool, ObservableObject {
    typealias Kind = PolyMeasureAnnotation.Kind

    let kind: Kind
    unowned let session: MeasureSession
    @Published private(set) var placed = 0
    private(set) var vertices: [CGPoint] = [] {
        didSet {
            if placed != vertices.count { placed = vertices.count }
        }
    }

    private(set) var index = 0
    private var page: PDFPage?
    private var before: [CGPoint] = []
    private var dragging = false
    private var ignoring = false

    init(_ kind: Kind, session: MeasureSession) {
        self.kind = kind
        self.session = session
    }

    var cursor: NSCursor {
        .crosshair
    }

    var canComplete: Bool {
        vertices.count >= kind.minimum
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        ignoring = false
        dragging = false
        if page != nil, hit.index != index {
            if canComplete {
                complete(editor: editor)
                ignoring = true
                return
            }
            cancel(editor: editor)
        }
        before = vertices
        guard vertices.isEmpty else { return }
        page = hit.page
        index = hit.index
        vertices = [session.snap(hit.point, from: nil, hit: hit)]
        editor.redraw(page: index)
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {
        guard !ignoring, page != nil, hit.index == index else { return }
        let point = _snap(hit)
        if dragging {
            vertices[vertices.count - 1] = point
        } else {
            vertices.append(point)
            dragging = true
        }
        editor.redraw(page: index)
    }

    func end(_ hit: PageHit, editor: DocumentEditor) {
        guard !ignoring, page != nil, hit.index == index, let start = vertices.first else { return }
        let point = _snap(hit)
        if dragging {
            vertices[vertices.count - 1] = point
            dragging = false
        } else {
            vertices.append(point)
        }
        let dropped = vertices.count == 2 && MeasureAnnotation.distance(vertices[1], start) * hit.zoom < 10
        if dropped {
            vertices.removeLast()
        }
        _record(from: before, editor: editor)
        if !dropped, MeasureAnnotation.distance(start, hit.point) * hit.zoom <= 22, vertices.count > kind.minimum {
            vertices.removeLast()
            if kind == .perimeter {
                vertices.append(start)
            }
            complete(editor: editor)
        }
        editor.redraw(page: index)
    }

    func key(_ event: NSEvent, editor: DocumentEditor) -> Bool {
        guard !vertices.isEmpty else { return false }
        switch event.keyCode {
        case 36, 76: complete(editor: editor)
        case 53: cancel(editor: editor)
        default: return false
        }
        return true
    }

    func complete(editor: DocumentEditor) {
        guard let page, canComplete else { return }
        let annotation = PolyMeasureAnnotation(kind: kind, vertices: vertices)
        let index = index
        cancel(editor: editor)
        session.add(annotation, on: page, at: index, name: kind == .area ? String(localized: "Area") : String(localized: "Perimeter"))
    }

    func cancel(editor: DocumentEditor) {
        editor.undoManager.removeAllActions(withTarget: self)
        vertices = []
        page = nil
        dragging = false
        editor.redraw(page: index)
    }

    func deactivate(editor: DocumentEditor) {
        if page != nil {
            cancel(editor: editor)
        }
    }

    func draw(on page: PDFPage, zoom: CGFloat, in context: CGContext) {
        guard page == self.page, let start = vertices.first else { return }
        PolyMeasureAnnotation.preview(kind, vertices: vertices, in: context)
        let arm = 15 / zoom
        context.saveGState()
        context.setStrokeColor(kind.tint.cgColor)
        context.setLineWidth(2 / zoom)
        context.move(to: CGPoint(x: start.x - arm, y: start.y))
        context.addLine(to: CGPoint(x: start.x + arm, y: start.y))
        context.move(to: CGPoint(x: start.x, y: start.y - arm))
        context.addLine(to: CGPoint(x: start.x, y: start.y + arm))
        context.strokePath()
        context.restoreGState()
        guard dragging, vertices.count > 1, let last = vertices.last else { return }
        let length = session.format.length(MeasureAnnotation.distance(vertices[vertices.count - 2], last))
        MeasureCaption(length, color: kind.tint)?.draw(
            at: CGPoint(x: last.x + 24 / zoom, y: last.y + 16 / zoom),
            angle: CGFloat(page.rotation) * .pi / 180,
            pill: true,
            in: context
        )
    }

    private func _snap(_ hit: PageHit) -> CGPoint {
        session.snap(hit.point, from: dragging ? vertices[vertices.count - 2] : vertices.last, hit: hit)
    }

    private func _record(from old: [CGPoint], editor: DocumentEditor) {
        guard old != vertices else { return }
        let undo = editor.undoManager
        let grouped = !undo.isUndoing && !undo.isRedoing
        if grouped { undo.beginUndoGrouping() }
        undo.registerUndo(withTarget: self) { tool in
            let now = tool.vertices
            tool.vertices = old
            tool._record(from: now, editor: editor)
            editor.redraw(page: tool.index)
        }
        if grouped { undo.endUndoGrouping() }
    }
}

@MainActor
final class CalibrateTool: PageTool, ObservableObject {
    enum Step {
        case first, second, length, manual, done
    }

    unowned let session: MeasureSession
    @Published private(set) var step = Step.first
    @Published var text = ""
    @Published var numerator = ""
    @Published var denominator = ""
    private var points: [CGPoint] = []
    private var page: PDFPage?
    private var index = 0
    private var previous: MeasureScale?

    init(session: MeasureSession) {
        self.session = session
    }

    var cursor: NSCursor {
        .crosshair
    }

    private var length: CGFloat {
        points.count == 2 ? MeasureAnnotation.distance(points[0], points[1]) : 0
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        guard step != .manual else { return }
        if step == .second, hit.index == index, let first = points.first {
            points = [first, session.snap(hit.point, from: first, hit: hit)]
        } else {
            editor.redraw(page: index)
            points = [session.snap(hit.point, from: nil, hit: hit)]
            page = hit.page
            index = hit.index
            step = .second
        }
        editor.redraw(page: index)
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {
        guard step == .second, hit.index == index, let first = points.first else { return }
        points = [first, session.snap(hit.point, from: first, hit: hit)]
        editor.redraw(page: index)
    }

    func end(_ hit: PageHit, editor: DocumentEditor) {
        guard step == .second, points.count == 2 else { return }
        guard length * hit.zoom >= 10 else {
            points.removeLast()
            editor.redraw(page: index)
            return
        }
        text = session.format.length(length)
        step = .length
        editor.redraw(page: index)
    }

    func key(_ event: NSEvent, editor: DocumentEditor) -> Bool {
        guard event.keyCode == 53, step != .first else { return false }
        restart(editor: editor)
        return true
    }

    func apply(editor: DocumentEditor) {
        guard length > 0, let inches = session.format.inches(from: text), inches > 0 else { return NSSound.beep() }
        _set(.calibrated(points: Double(length), inches: inches, metric: session.format.unit.isMetric))
        points = []
        editor.redraw(page: index)
    }

    func manual(editor: DocumentEditor) {
        (numerator, denominator) = session.format.scaleParts
        points = []
        step = .manual
        editor.redraw(page: index)
    }

    func applyManual() {
        guard let scale = session.format.manualScale(numerator: numerator, denominator: denominator) else { return NSSound.beep() }
        _set(scale)
    }

    func reset(editor: DocumentEditor) {
        var restored = session.format
        restored.scale = previous
        session.change(restored, name: String(localized: "Calibrate"))
        restart(editor: editor)
    }

    func restart(editor: DocumentEditor) {
        points = []
        step = .first
        editor.redraw(page: index)
    }

    func deactivate(editor: DocumentEditor) {
        restart(editor: editor)
    }

    func draw(on page: PDFPage, zoom: CGFloat, in context: CGContext) {
        guard page == self.page, !points.isEmpty else { return }
        let color = NSColor.controlAccentColor
        context.saveGState()
        context.setStrokeColor(color.cgColor)
        context.setFillColor(color.cgColor)
        context.setLineWidth(1.5 / zoom)
        for point in points {
            context.fillEllipse(in: CGRect(x: point.x - 3 / zoom, y: point.y - 3 / zoom, width: 6 / zoom, height: 6 / zoom))
        }
        if points.count == 2 {
            context.addLines(between: points)
            context.strokePath()
        }
        context.restoreGState()
        guard points.count == 2 else { return }
        let label = step == .length ? text : session.format.length(length)
        let middle = CGPoint(x: (points[0].x + points[1].x) / 2, y: (points[0].y + points[1].y) / 2)
        MeasureCaption(label, color: color)?.draw(at: middle, angle: CGFloat(page.rotation) * .pi / 180, pill: true, in: context)
    }

    private func _set(_ scale: MeasureScale) {
        var next = session.format
        previous = next.scale
        next.scale = scale
        session.change(next, name: String(localized: "Calibrate"))
        step = .done
    }
}
