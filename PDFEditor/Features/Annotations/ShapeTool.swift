#if os(macOS)
import AppKit
#else
import UIKit
#endif

@MainActor
final class ShapeTool: AnnotatingTool {
    static let defaultSize: CGFloat = 72

    let kind: ShapeKind
    private let settings: AnnotationsSettings
    private var box: BoxDrag?

    init(_ kind: ShapeKind, settings: AnnotationsSettings) {
        self.kind = kind
        self.settings = settings
    }

    var button: AnnotationsTool {
        .shapes
    }

    var params: ToolKind? {
        kind.params
    }

    var cursor: Cursor {
        .crosshair
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        box = BoxDrag(hit, least: kind.isLine ? 0 : settings[kind.params].width)
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {
        box?.track(hit, line: kind.isLine)
        editor.preview(page: hit.index)
    }

    func end(_ hit: PageHit, editor: DocumentEditor) {
        guard var box else { return }
        box.track(hit, line: kind.isLine)
        self.box = nil
        let frame = box.isClick(zoom: hit.zoom)
            ? box.centered(CGSize(width: Self.defaultSize, height: kind.isLine ? 0 : Self.defaultSize))
            : kind.isLine ? nil : box.bounds
        let (a, b) = frame.map { (CGPoint(x: $0.minX, y: $0.minY), CGPoint(x: $0.maxX, y: $0.maxY)) } ?? (box.start, box.current)
        let annot = Self.make(kind, from: a, to: b, params: settings[kind.params], in: editor.doc, author: settings.author)
        AnnotationArt.refresh(annot)
        editor.add([annot], to: box.page, name: kind.params.name)
        editor.select([annot])
    }

    func draws(_ layer: ToolLayer, on page: Page) -> Bool {
        layer == .decor && page == box?.page && box?.moved == true
    }

    func draw(on page: Page, zoom: CGFloat, in context: CGContext) {
        guard let box, page == box.page, box.moved else { return }
        let params = settings[kind.params]
        params.prepare(context)
        guard !kind.isLine else { return context.strokeLineSegments(between: [box.start, box.current]) }
        let path = Cloud.outline(
            box.bounds,
            ellipse: kind == .ellipse,
            width: params.width,
            intensity: params.cloud
        )
        context.paint(path, fill: params.fill.platform, hatch: params.hatch, stroke: params.color.platform)
    }

    static func make(_ kind: ShapeKind, from a: CGPoint, to b: CGPoint, params: ToolParams, in doc: Doc, author: String) -> Annot {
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
