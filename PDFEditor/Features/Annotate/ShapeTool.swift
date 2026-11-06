#if os(macOS)
import AppKit
#else
import UIKit
#endif

@MainActor
final class ShapeTool: AnnotatingTool {
    static let defaultSize: CGFloat = 72

    let kind: ShapeKind
    private let settings: AnnotateSettings
    private var page: Page?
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

    var cursor: Cursor {
        .crosshair
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        page = hit.page
        start = hit.point.clamped(in: hit.page.cropBox)
        current = start
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {
        guard hit.page == page else { return }
        current = _point(hit)
        editor.preview(page: hit.index)
    }

    func end(_ hit: PageHit, editor: DocumentEditor) {
        guard let page else { return }
        if hit.page == page {
            current = _point(hit)
        }
        self.page = nil
        var (a, b) = (start, current)
        if a.distance(to: b) < 2 / hit.zoom {
            let size = Self.defaultSize, half = size / 2
            let box = CGRect(x: a.x - half, y: kind.isLine ? a.y : a.y - half, width: size, height: kind.isLine ? 0 : size)
                .clamped(in: page.cropBox)
            (a, b) = (CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.maxY))
        }
        let annot = make(from: a, to: b, params: settings[kind.params], in: editor.doc, author: settings.author)
        AnnotationArt.refresh(annot)
        editor.add([annot], to: page, name: kind.params.name)
        editor.select([annot])
    }

    func draws(_ layer: ToolLayer, on page: Page) -> Bool {
        layer == .decor && page == self.page && start != current
    }

    func draw(on page: Page, zoom: CGFloat, in context: CGContext) {
        guard page == self.page, start != current else { return }
        let params = settings[kind.params]
        params.prepare(context)
        guard !kind.isLine else { return context.strokeLineSegments(between: [start, current]) }
        let path = Cloud.outline(
            CGRect(bounding: [start, current]),
            ellipse: kind == .ellipse,
            width: params.width,
            intensity: params.cloud
        )
        context.paint(path, fill: params.fill.platform, hatch: params.hatch, stroke: params.color.platform)
    }

    func make(from a: CGPoint, to b: CGPoint, params: ToolParams, in doc: Doc, author: String) -> Annot {
        let tool = kind.params
        guard kind.isLine else {
            let margin = Cloud.margin(width: params.width, intensity: params.cloud, ellipse: kind == .ellipse)
            let bounds = CGRect(bounding: [a, b]).insetBy(dx: -margin, dy: -margin)
            let annot = Annot.make(kind == .rect ? "Square" : "Circle", rect: bounds, in: doc, author: author)
            annot.stroke = params.faded(params.color, kind: tool)
            annot.fill = params.faded(params.fill, kind: tool)
            annot.setBorder(width: params.width, dash: params.border.dash)
            annot.cloud = params.cloud
            annot.margin = margin
            annot.hatch = params.hatch
            annot.blend = params.blend
            return annot
        }
        let annot = Annot.make("Line", rect: Self.lineRect(a, b, width: params.width), in: doc, author: author)
        annot.line = (a, b)
        annot.endings = (kind == .doubleArrow ? "OpenArrow" : "None", kind == .line ? "None" : "OpenArrow")
        annot.intent = kind == .line ? nil : "LineArrow"
        annot.stroke = params.faded(params.color, kind: tool)
        annot.setBorder(width: params.width, dash: params.border.dash)
        annot.blend = params.blend
        return annot
    }

    static func lineRect(_ a: CGPoint, _ b: CGPoint, width: CGFloat) -> CGRect {
        let pad = width * 4 + 2
        return CGRect(bounding: [a, b]).insetBy(dx: -pad, dy: -pad)
    }

    private func _point(_ hit: PageHit) -> CGPoint {
        _constrain(hit.point, shift: hit.event.modifierFlags.contains(.shift)).clamped(in: hit.page.cropBox)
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

extension ToolParams {
    func faded(_ base: RGBA, kind: ToolKind) -> RGBA {
        kind.hasOpacity ? base.with(alpha: base.a * opacity) : base
    }

    func prepare(_ context: CGContext) {
        context.setStrokeColor(color.platform.cgColor)
        context.setFillColor(fill.platform.cgColor)
        context.setLineWidth(width)
        context.setLineDash(phase: 0, lengths: border.dash)
        context.setAlpha(opacity)
    }
}
