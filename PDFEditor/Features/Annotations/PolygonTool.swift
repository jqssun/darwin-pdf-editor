#if os(macOS)
import AppKit
#else
import UIKit
#endif

@MainActor
final class PolygonTool: VertexTool, AnnotatingTool {
    let shape: ShapeKind
    private let settings: AnnotationsSettings

    init(_ shape: ShapeKind, settings: AnnotationsSettings) {
        self.shape = shape
        self.settings = settings
        if shape == .polyline {
            super.init(minimum: 2, closing: .none, hints: PolygonTool._hints(polyline: true))
        } else {
            super.init(minimum: 3, hints: PolygonTool._hints(polyline: false))
        }
    }

    var button: AnnotationsTool {
        .shapes
    }

    var params: ToolKind? {
        shape.params
    }

    override var tint: PlatformColor {
        settings[shape.params].color.platform
    }

    private var _closed: Bool {
        shape == .polygon
    }

    override func command(_ key: KeyCommand, editor: DocumentEditor) -> Bool {
        super.command(key, editor: editor) || leave(key, editor: editor)
    }

    override func finish(_ vertices: [CGPoint], on page: Page, at index: Int, editor: DocumentEditor) {
        let annot = Self.make(shape, vertices, params: settings[shape.params], in: editor.doc, author: settings.author)
        AnnotationArt.refresh(annot)
        editor.add([annot], to: page, name: shape.params.name)
        editor.select([annot])
    }

    override func draw(on page: Page, zoom: CGFloat, in context: CGContext) {
        if page == self.page, vertices.count > 1 {
            let params = settings[shape.params]
            context.saveGState()
            params.prepare(context)
            context.setLineJoin(.round)
            let path = Cloud.polygon(vertices, closed: false, width: params.width, intensity: _closed ? params.cloud : nil)
            context.paint(
                path,
                fill: _closed ? params.fill.platform : nil,
                hatch: _closed ? params.hatch : nil,
                stroke: params.color.platform
            )
            context.restoreGState()
        }
        super.draw(on: page, zoom: zoom, in: context)
    }

    static func make(_ shape: ShapeKind, _ vertices: [CGPoint], params: ToolParams, in doc: Doc, author: String) -> Annot {
        let kind = shape.params, closed = shape == .polygon
        let cloud = closed ? params.cloud : nil
        let frame = Cloud.frame(vertices, width: params.width, intensity: cloud)
        let annot = Annot.make(closed ? "Polygon" : "PolyLine", rect: frame, in: doc, author: author)
        annot.vertices = vertices
        annot.stroke = params.faded(params.color, kind: kind)
        if closed {
            annot.fill = params.faded(params.fill, kind: kind)
            annot.hatch = params.hatch
        }
        annot.setBorder(width: params.width, dash: params.border.dash)
        annot.clouded(cloud)
        annot.blend = params.blend
        return annot
    }

    private static func _hints(polyline: Bool) -> Hints {
        polyline
            ? Platform.tip(
                click: Hints(
                    start: "Click to put the starting point of a polyline.",
                    next: "Click to put the next one",
                    end: "Click Complete to finish."
                ),
                tap: Hints(
                    start: "Tap to put the starting point of a polyline.",
                    next: "Tap to put the next one",
                    end: "Tap Complete to finish."
                )
            )
            : Platform.tip(
                click: Hints(
                    start: "Click to put the starting point of a polygon.",
                    next: "Click to put the next one",
                    end: "Click Complete to close the polygon."
                ),
                tap: Hints(
                    start: "Tap to put the starting point of a polygon.",
                    next: "Tap to put the next one",
                    end: "Tap Complete to close the polygon."
                )
            )
    }
}
