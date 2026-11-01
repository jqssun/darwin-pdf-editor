import AppKit
import PDFKit

@MainActor
final class PolygonTool: VertexTool, AnnotatingTool {
    let shape: ShapeKind
    private let settings: AnnotateSettings

    init(_ shape: ShapeKind, settings: AnnotateSettings) {
        self.shape = shape
        self.settings = settings
        if shape == .polyline {
            super.init(minimum: 2, closing: .none, hints: Hints(
                start: "Click to put the starting point of a polyline.",
                next: "Click to put the next one",
                end: "Click Complete to finish."
            ))
        } else {
            super.init(minimum: 3, hints: Hints(
                start: "Click to put the starting point of a polygon.",
                next: "Click to put the next one",
                end: "Click Complete to close the polygon."
            ))
        }
    }

    var button: AnnotateTool {
        .shapes
    }

    var params: ToolKind? {
        shape.params
    }

    override var tint: NSColor {
        settings[shape.params].color.ns
    }

    private var _closed: Bool {
        shape == .polygon
    }

    override func key(_ event: NSEvent, editor: DocumentEditor) -> Bool {
        super.key(event, editor: editor) || leave(event, editor: editor)
    }

    override func finish(_ vertices: [CGPoint], on page: PDFPage, at index: Int, editor: DocumentEditor) {
        Annotate.add([_make(vertices)], to: page, index: index, name: shape.params.name, editor: editor)
    }

    override func draw(on page: PDFPage, zoom: CGFloat, in context: CGContext) {
        if page == self.page, vertices.count > 1 {
            let params = settings[shape.params]
            context.saveGState()
            params.prepare(context)
            context.setLineJoin(.round)
            let path = Cloud.polygon(vertices, closed: false, width: params.width, intensity: params.cloud)
            context.paint(path, fill: _closed ? params.fill.ns : nil, hatch: _closed ? params.hatch : nil, stroke: params.color.ns)
            context.restoreGState()
        }
        super.draw(on: page, zoom: zoom, in: context)
    }

    private func _make(_ vertices: [CGPoint]) -> StyledAnnotation {
        let params = settings[shape.params]
        let frame = Cloud.frame(vertices, width: params.width, intensity: params.cloud)
        let annotation = StyledAnnotation(_closed ? .polygon : .polyLine, bounds: frame, author: settings.author)
        annotation.vertices = vertices
        annotation.stroke = params.color
        if _closed {
            annotation.fill = params.fill
            annotation.hatch = params.hatch
        }
        annotation.border = PDFBorder(width: params.width, dash: params.border.dash)
        annotation.opacity = params.opacity
        annotation.cloud = params.cloud
        return annotation
    }
}
