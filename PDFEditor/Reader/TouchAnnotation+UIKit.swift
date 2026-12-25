#if os(iOS)
import CoreGraphics

@MainActor
final class TouchHit {
    let hit: PageHit
    let acts: Bool
    private let scope: (Annot) -> Bool
    private(set) lazy var target = TouchAnnotation.annotation(at: hit, where: scope)

    init(_ hit: PageHit, acts: Bool, editor: DocumentEditor) {
        self.hit = hit
        self.acts = acts
        scope = TouchAnnotation.scope(editor)
    }

    var double: Bool {
        guard hit.event.clickCount == 2 else { return false }
        guard let target, target.subtype == "Widget" else { return true }
        return target.field.kind?.actsOnRelease != true
    }
}

@MainActor
enum TouchAnnotation {
    private struct Candidate {
        let annot: Annot
        let subtype: String
        let rect: CGRect

        var area: CGFloat {
            rect.width * rect.height
        }
    }

    static let markups: Set = ["Highlight", "Underline", "StrikeOut", "Squiggly"]
    private static let movables: Set = [
        "FreeText", "Square", "Circle", "Line", "Ink", "PolyLine", "Polygon", "Stamp", "Text", "FileAttachment", "Widget"
    ]
    private static let radius: CGFloat = 20
    private static let minimum: CGFloat = 60

    static func scope(_ editor: DocumentEditor) -> (Annot) -> Bool {
        if editor.tool is FillTool { return \.isActive }
        let forms = editor.mode == .forms, pointing = editor.pointing
        return { annot in
            if annot.isWidget { return forms || pointing && annot.isActive }
            return !annot.flags.contains(.readOnly) && (!forms || annot.subtype == "Link")
        }
    }

    static func annotation(at hit: PageHit, of types: [String]) -> Annot? {
        annotation(at: hit) { types.contains($0.subtype) && !$0.flags.contains(.readOnly) }
    }

    static func annotation(at hit: PageHit, where match: (Annot) -> Bool) -> Annot? {
        let candidates = hit.page.annots.compactMap { annot -> Candidate? in
            guard annot.isVisible, match(annot) else { return nil }
            return Candidate(annot: annot, subtype: annot.subtype, rect: annot.rect)
        }
        for padded in [false, true] {
            var best: Candidate?
            for candidate in candidates where _hits(candidate, hit, padded: padded) {
                if candidate.subtype == "Link" { return candidate.annot }
                if best.map({ candidate.area <= $0.area }) != false { best = candidate }
            }
            if let best { return best.annot }
        }
        return nil
    }

    static func movable(_ annot: Annot) -> Bool {
        movables.contains(annot.subtype) && !annot.flags.contains(.locked) && !annot.isFrozen
    }

    static func moves(_ selection: [Annot]) -> Bool {
        !selection.isEmpty && selection.allSatisfy(movable)
    }

    static func moving(_ editor: DocumentEditor) -> Bool {
        !(editor.tool is InkTool) && moves(editor.pointer.selection)
    }

    static func grabs(_ touch: TouchHit, editor: DocumentEditor) -> Bool {
        if moving(editor) { return editor.pointer.holds(touch.hit) }
        guard !(editor.tool is ActionTool), let target = touch.target else { return false }
        return ["Text", "FileAttachment"].contains(target.subtype) && movable(target)
    }

    private static func _hits(_ candidate: Candidate, _ hit: PageHit, padded: Bool) -> Bool {
        let r = radius / hit.zoom
        let point = hit.point
        let annot = candidate.annot
        let rect = candidate.rect
        switch candidate.subtype {
        case "Highlight", "Underline", "StrikeOut", "Squiggly":
            return annot.quads.contains { $0.bounds.contains(point) }
        case "Square", "Circle":
            return _shape(annot, point, r: r)
        case "Ink":
            let t = r + annot.borderWidth / 2
            return annot.ink.contains { path in zip(path, path.dropFirst()).contains { _near(point, $0, $1, t) } }
        case "PolyLine", "Polygon", "Line":
            let t = r + annot.borderWidth / 2
            let points = candidate.subtype == "Line" ? annot.line.map { [$0.start, $0.end] } ?? [] : annot.vertices
            let closing = candidate.subtype == "Polygon" && points.count > 2 ? [(points[points.count - 1], points[0])] : []
            if (Array(zip(points, points.dropFirst())) + closing).contains(where: { _band(point, $0, $1, t) }) { return true }
            guard candidate.subtype == "Polygon", (annot.fill?.a ?? 0) > 0 else { return false }
            let path = CGMutablePath()
            path.addLines(between: points)
            path.closeSubpath()
            return path.contains(point)
        case "FreeText":
            let t = r + annot.borderWidth / 2
            if annot.inner.insetBy(dx: -t, dy: -t).contains(point) { return true }
            let callout = annot.callout
            return zip(callout, callout.dropFirst()).contains { _near(point, $0, $1, t) }
        case "Text", "FileAttachment", "Sound":
            return CGRect(x: rect.minX, y: rect.maxY - 2 * r, width: 2 * r, height: 2 * r).contains(point)
        case "Stamp", "Link", "Caret", "Widget":
            guard padded else { return rect.contains(point) }
            let low = minimum / hit.zoom
            guard rect.width < low || rect.height < low else { return false }
            return rect.insetBy(dx: -max(0, low / 2 - rect.width / 2), dy: -max(0, low / 2 - rect.height / 2)).contains(point)
        default:
            return false
        }
    }

    private static func _shape(_ annot: Annot, _ point: CGPoint, r: CGFloat) -> Bool {
        let circle = annot.subtype == "Circle"
        let inside = { (box: CGRect) -> Bool in
            guard circle else { return box.contains(point) }
            guard box.width > 0, box.height > 0 else { return false }
            let dx = (point.x - box.midX) / (box.width / 2)
            let dy = (point.y - box.midY) / (box.height / 2)
            return dx * dx + dy * dy <= 1
        }
        guard inside(annot.rect.insetBy(dx: -r, dy: -r)) else { return false }
        if (annot.fill?.a ?? 0) > 0 || annot.hatch != nil { return true }
        let inner = annot.inner.insetBy(dx: annot.borderWidth / 2, dy: annot.borderWidth / 2)
        if r >= inner.width / 2 || r >= inner.height / 2 { return true }
        return !inside(inner.insetBy(dx: r, dy: r))
    }

    private static func _near(_ point: CGPoint, _ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> Bool {
        let length = a.distance(to: b)
        guard length > 0 else { return false }
        let line = abs((b.x - a.x) * (a.y - point.y) - (a.x - point.x) * (b.y - a.y)) / length
        let middle = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        return line <= t && point.distance(to: middle) <= t + length / 2
    }

    private static func _band(_ point: CGPoint, _ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> Bool {
        let length = a.distance(to: b)
        guard length > 0 else { return false }
        let ux = (b.x - a.x) / length
        let uy = (b.y - a.y) / length
        let along = (point.x - a.x) * ux + (point.y - a.y) * uy
        let across = abs(-(point.x - a.x) * uy + (point.y - a.y) * ux)
        return along >= -t && along <= length + t && across <= t
    }
}
#endif
