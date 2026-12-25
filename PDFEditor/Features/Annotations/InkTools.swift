#if os(macOS)
import AppKit
#else
import UIKit
#endif

@MainActor
final class PenTool: AnnotatingTool {
    private struct Last {
        let annot: Annot
        let end: TimeInterval
        let params: ToolParams
    }

    static let joinWindow: TimeInterval = 2.5

    private let settings: AnnotationsSettings
    private var points: [InkPoint] = []
    private var page: Page?
    private var start: TimeInterval = 0
    private var last: Last?
    private var lastPressure: PointerEvent?
    private var smoother = InkPressure()

    init(settings: AnnotationsSettings) {
        self.settings = settings
    }

    var button: AnnotationsTool {
        .pen
    }

    var params: ToolKind? {
        .pen
    }

    var cursor: Cursor {
        .crosshair
    }

    func pressure(_ event: PointerEvent) {
        lastPressure = event
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        page = hit.page
        start = hit.event.timestamp
        smoother = InkPressure()
        points = [_point(hit)]
    }

    func drag(_ hits: [PageHit], editor: DocumentEditor) {
        let start = points.count
        var index: Int?
        for hit in hits {
            guard hit.page == page, let previous = points.last, hit.point.distance(to: previous.point) > 0.5 / hit.zoom else { continue }
            points.append(_point(hit))
            index = hit.index
        }
        guard let index else { return }
        editor.preview(page: index, rect: points.segments(from: start))
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {
        drag([hit], editor: editor)
    }

    func end(_ hit: PageHit, editor: DocumentEditor) {
        guard let page, !points.isEmpty else { return }
        if hit.page == page, hit.point != points.last?.point {
            points.append(_point(hit))
        }
        let stroke = points
        let params = settings[.pen]
        points = []
        self.page = nil
        let annot: Annot
        if let last, last.annot.page == page, last.params.color == params.color, last.params.width == params.width,
           last.params.blend == params.blend, start - last.end < Self.joinWindow
        {
            annot = last.annot
            editor.perform(ToolKind.pen.name) { annot.strokes += [stroke] }
        } else {
            annot = Self.make([stroke], params: params, in: editor.doc, author: settings.author)
            AnnotationArt.refresh(annot)
            editor.add([annot], to: page, name: ToolKind.pen.name)
        }
        last = Last(annot: annot, end: hit.event.timestamp, params: params)
        editor.pick([annot])
    }

    func draws(_ layer: ToolLayer, on page: Page) -> Bool {
        layer == .decor && page == self.page && !points.isEmpty
    }

    static func make(_ strokes: [[InkPoint]], params: ToolParams, in doc: Doc, author: String) -> Annot {
        let annot = Annot.make("Ink", rect: .zero, in: doc, author: author)
        annot.stroke = params.color
        annot.setBorder(width: params.width)
        annot.blend = params.blend
        annot.strokes = strokes
        return annot
    }

    func draw(on page: Page, zoom: CGFloat, in context: CGContext) {
        guard page == self.page else { return }
        InkSignature.stroke([points], color: settings[.pen].color.platform, in: context)
    }

    private func _point(_ hit: PageHit) -> InkPoint {
        let params = settings[.pen]
        guard params.variable else { return InkPoint(point: hit.point, width: params.width) }
        return InkPoint(
            point: hit.point,
            width: smoother.width(params.width, factor: InkPressure.factor(hit.event, pressure: lastPressure))
        )
    }
}

@MainActor
final class EraserTool: AnnotatingTool {
    private let settings: AnnotationsSettings
    private var page: Page?
    private var brush: CGPoint?
    private var radius: CGFloat = 0
    private var erased = false

    init(settings: AnnotationsSettings) {
        self.settings = settings
    }

    var button: AnnotationsTool {
        .eraser
    }

    var params: ToolKind? {
        .eraser
    }

    var cursor: Cursor {
        .crosshair
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        page = hit.page
        brush = nil
        erased = false
        radius = settings[.eraser].size / 2 / hit.zoom
        editor.begin()
        _erase(to: [hit.point], editor: editor, index: hit.index)
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {
        drag([hit], editor: editor)
    }

    func drag(_ hits: [PageHit], editor: DocumentEditor) {
        let hits = hits.filter { $0.page == page }
        guard let last = hits.last else { return }
        _erase(to: hits.map(\.point), editor: editor, index: last.index)
    }

    func end(_ hit: PageHit, editor: DocumentEditor) {
        guard let page else { return }
        if hit.page == page {
            _erase(to: [hit.point], editor: editor, index: hit.index)
        }
        self.page = nil
        brush = nil
        if erased {
            editor.commit(ToolKind.eraser.name)
        } else {
            editor.cancel()
        }
    }

    func draws(_ layer: ToolLayer, on page: Page) -> Bool {
        layer == .decor && page == self.page && brush != nil
    }

    func draw(on page: Page, zoom: CGFloat, in context: CGContext) {
        guard page == self.page, let brush else { return }
        context.setStrokeColor(PlatformColor.secondaryLabel.cgColor)
        context.setLineWidth(1 / zoom)
        context.strokeEllipse(in: CGRect(x: brush.x - radius, y: brush.y - radius, width: radius * 2, height: radius * 2))
    }

    private func _erase(to points: [CGPoint], editor: DocumentEditor, index: Int) {
        guard let page, var from = brush ?? points.first else { return }
        var centers: [CGPoint] = []
        for point in points {
            let steps = max(1, Int(ceil(point.distance(to: from) / (radius / 2))))
            centers += (1 ... steps).map { step in
                let t = CGFloat(step) / CGFloat(steps)
                return CGPoint(x: from.x + (point.x - from.x) * t, y: from.y + (point.y - from.y) * t)
            }
            from = point
        }
        brush = from
        let magic = settings[.eraser].magic
        for annot in page.annots where Self.erasable(annot) {
            let strokes = annot.strokes
            guard centers.contains(where: { Geometry.hits(strokes, at: $0, radius: radius) }) else { continue }
            erased = true
            let left = magic
                ? strokes.filter { stroke in !centers.contains { Geometry.hits([stroke], at: $0, radius: radius) } }
                : centers.reduce(strokes) { Geometry.cut($0, at: $1, radius: radius) }
            if left.isEmpty {
                page.delete([annot])
            } else {
                annot.strokes = left
            }
        }
        editor.redraw(page: index)
    }

    static func erasable(_ annot: Annot) -> Bool {
        annot.subtype == "Ink" && !annot.isSignature
    }
}

private extension [InkPoint] {
    func segments(from start: Int) -> CGRect? {
        guard start > 0, start < count else { return nil }
        let width = self[0].width
        if self[..<start].allSatisfy({ $0.width == width }), self[start...].contains(where: { $0.width != width }) { return nil }
        return (start ..< count).reduce(CGRect.null) { area, index in
            let (a, b) = (self[index - 1], self[index])
            let pad = Swift.max(a.width, b.width) / 2
            return area.union(CGRect(corners: a.point, b.point).insetBy(dx: -pad, dy: -pad))
        }
    }
}
