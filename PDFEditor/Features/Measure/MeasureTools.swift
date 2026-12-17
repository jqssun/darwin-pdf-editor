#if os(macOS)
import AppKit
#else
import UIKit
#endif

@MainActor
final class DistanceTool: PageTool {
    unowned let session: MeasureSession
    private var from: CGPoint?
    private var to: CGPoint?
    private var page: Page?
    private var index = 0

    init(session: MeasureSession) {
        self.session = session
    }

    var cursor: Cursor {
        .crosshair
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        page = hit.page
        index = hit.index
        from = session.snap(hit.point, from: nil, hit: hit).clamped(in: hit.page.cropBox)
        to = from
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {
        guard let from, hit.page == page else { return }
        to = session.snap(hit.point, from: from, hit: hit).clamped(in: hit.page.cropBox)
        editor.preview(page: index)
    }

    func end(_ hit: PageHit, editor: DocumentEditor) {
        drag(hit, editor: editor)
        defer { deactivate(editor: editor) }
        guard let from, let to, let page, from.distance(to: to) * hit.zoom >= 25 else { return }
        session.add(.distance, [from, to], to: page)
    }

    func draws(_ layer: ToolLayer, on page: Page) -> Bool {
        layer == .decor && page == self.page && from != nil && to != nil && from != to
    }

    func draw(on page: Page, zoom: CGFloat, in context: CGContext) {
        guard page == self.page, let from, let to, from != to else { return }
        let caption = session.format.length(from.distance(to: to), units: false)
        MeasureArt.preview(from: from, to: to, caption: caption, rotation: page.rotation, in: context)
    }

    func deactivate(editor: DocumentEditor) {
        guard from != nil else { return }
        from = nil
        to = nil
        editor.preview(page: index)
    }
}

@MainActor
final class PolyTool: VertexTool {
    let kind: MeasureKind
    unowned let session: MeasureSession

    init(_ kind: MeasureKind, session: MeasureSession) {
        self.kind = kind
        self.session = session
        super.init(minimum: kind.minimum, closing: kind == .perimeter ? .explicit : .implicit, hints: PolyTool._hints(kind))
    }

    override var tint: PlatformColor {
        kind.tint.platform
    }

    override func snap(_ hit: PageHit, from anchor: CGPoint?) -> CGPoint {
        session.snap(hit.point, from: anchor, hit: hit)
    }

    override func finish(_ vertices: [CGPoint], on page: Page, at index: Int, editor: DocumentEditor) {
        session.add(kind, vertices, to: page)
    }

    override func draw(on page: Page, zoom: CGFloat, in context: CGContext) {
        guard page == self.page, !vertices.isEmpty else { return }
        MeasureArt.preview(kind, vertices: vertices, in: context)
        super.draw(on: page, zoom: zoom, in: context)
        guard dragging, vertices.count > 1, let last = vertices.last else { return }
        let length = session.format.length(vertices[vertices.count - 2].distance(to: last))
        MeasureCaption(length, color: tint)?.draw(
            at: CGPoint(x: last.x + 24 / zoom, y: last.y + 16 / zoom),
            angle: CGFloat(page.rotation) * .pi / 180,
            pill: true,
            in: context
        )
    }

    private static func _hints(_ kind: MeasureKind) -> Hints {
        kind == .area
            ? Platform.tip(
                click: Hints(
                    start: "Click on any vertex of the shape you are measuring.",
                    next: "Click the next vertex.",
                    end: "Click Complete to calculate the area."
                ),
                tap: Hints(
                    start: "Tap any vertex of the shape you are measuring.",
                    next: "Tap the next vertex.",
                    end: "Tap Complete to calculate the area."
                )
            )
            : Platform.tip(
                click: Hints(
                    start: "Click the starting point of the path.",
                    next: "Click the next point.",
                    end: "Click Complete to finish the path."
                ),
                tap: Hints(
                    start: "Tap the starting point of the path.",
                    next: "Tap the next point.",
                    end: "Tap Complete to finish the path."
                )
            )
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
    private var page: Page?
    private var index = 0
    private var previous: MeasureScale?

    init(session: MeasureSession) {
        self.session = session
    }

    var cursor: Cursor {
        .crosshair
    }

    private var length: CGFloat {
        points.count == 2 ? points[0].distance(to: points[1]) : 0
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        guard step != .manual else { return }
        if step == .second, hit.index == index, let first = points.first {
            points = [first, session.snap(hit.point, from: first, hit: hit)]
        } else {
            editor.preview(page: index)
            points = [session.snap(hit.point, from: nil, hit: hit)]
            page = hit.page
            index = hit.index
            step = .second
        }
        editor.preview(page: index)
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {
        guard step == .second, hit.index == index, let first = points.first else { return }
        points = [first, session.snap(hit.point, from: first, hit: hit)]
        editor.preview(page: index)
    }

    func end(_ hit: PageHit, editor: DocumentEditor) {
        guard step == .second, points.count == 2 else { return }
        guard length * hit.zoom >= 10 else {
            points.removeLast()
            editor.preview(page: index)
            return
        }
        text = session.format.length(length)
        step = .length
        editor.preview(page: index)
    }

    func command(_ key: KeyCommand, editor: DocumentEditor) -> Bool {
        guard key == .cancel, step != .first else { return false }
        restart(editor: editor)
        return true
    }

    func apply(editor: DocumentEditor) {
        guard length > 0, let inches = session.format.inches(from: text), inches > 0 else { return Platform.beep() }
        _set(.calibrated(points: Double(length), inches: inches, metric: session.format.unit.isMetric))
        points = []
        editor.preview(page: index)
    }

    func manual(editor: DocumentEditor) {
        (numerator, denominator) = session.format.scaleParts
        points = []
        step = .manual
        editor.preview(page: index)
    }

    func applyManual() {
        guard let scale = session.format.manualScale(numerator: numerator, denominator: denominator) else { return Platform.beep() }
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
        editor.preview(page: index)
    }

    func deactivate(editor: DocumentEditor) {
        restart(editor: editor)
    }

    func draws(_ layer: ToolLayer, on page: Page) -> Bool {
        layer == .decor && page == self.page && !points.isEmpty
    }

    func draw(on page: Page, zoom: CGFloat, in context: CGContext) {
        guard page == self.page, !points.isEmpty else { return }
        let color = PlatformColor.accent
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
