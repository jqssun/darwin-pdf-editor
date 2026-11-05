#if os(iOS)
import CoreGraphics

extension MarkupTool {
    func route(_ hit: PageHit, editor: DocumentEditor) -> TapRoute {
        guard hit.event.clickCount == 1, TouchAnnotation.annotation(at: hit, of: kind.markup.map { [$0] } ?? []) == nil else { return .common }
        return editor.selectTool.word(at: hit, editor: editor) == nil ? .common : .tool
    }

    func tap(_ hit: PageHit, editor: DocumentEditor) {
        guard let word = editor.selectTool.word(at: hit, editor: editor) else { return }
        Markup.apply(kind, params: settings[kind], to: word, editor: editor, author: settings.author)
    }
}

extension PenTool {
    func route(_ hit: PageHit, editor: DocumentEditor) -> TapRoute {
        hit.event.clickCount == 1 ? .tool : .common
    }
}

extension EraserTool {
    func route(_ hit: PageHit, editor: DocumentEditor) -> TapRoute {
        hit.event.clickCount == 1 ? .tool : .common
    }
}

extension ShapeTool {
    func route(_ hit: PageHit, editor: DocumentEditor) -> TapRoute {
        hit.event.clickCount == 1 ? .commonFirst : .common
    }
}

extension DistanceTool {
    func route(_ hit: PageHit, editor: DocumentEditor) -> TapRoute {
        hit.event.clickCount == 1 ? .commonFirst : .common
    }
}

extension VertexTool {
    func route(_ hit: PageHit, editor: DocumentEditor) -> TapRoute {
        guard page == nil, hit.event.clickCount == 1, let found = TouchAnnotation.annotation(at: hit) else { return .tool }
        let same = switch self {
        case let tool as PolygonTool: found.subtype == (tool.shape == .polyline ? "PolyLine" : "Polygon") && MeasureKind(found) == nil
        case let tool as PolyTool: MeasureKind(found) == tool.kind
        default: false
        }
        return same ? .common : .tool
    }
}

extension TextBoxTool {
    func route(_ hit: PageHit, editor: DocumentEditor) -> TapRoute {
        TouchAnnotation.annotation(at: hit)?.subtype == "FreeText" ? .common : .tool
    }
}
#endif
