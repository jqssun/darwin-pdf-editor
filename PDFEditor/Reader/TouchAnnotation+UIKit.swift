#if os(iOS)
import UIKit

@MainActor
enum TouchAnnotation {
    private static let radius: CGFloat = 20
    private static let minimum: CGFloat = 60

    static func annotation(at hit: PageHit, of types: [String]? = nil) -> Annot? {
        let annots = hit.page.annots.filter {
            $0.isVisible && !$0.flags.contains(.readOnly) && !($0.subtype == "Widget" && $0.field.isReadOnly)
                && types?.contains($0.subtype) != false
        }
        var found = annots.filter { _hits($0, hit, padded: false) }
        if found.isEmpty { found = annots.filter { _hits($0, hit, padded: true) } }
        if let link = found.first(where: { $0.subtype == "Link" }) { return link }
        return found.enumerated().min { a, b in
            let (x, y) = (a.element.rect.width * a.element.rect.height, b.element.rect.width * b.element.rect.height)
            return x != y ? x < y : a.offset > b.offset
        }?.element
    }

    static func movable(_ annot: Annot) -> Bool {
        let types: Set = ["FreeText", "Square", "Circle", "Line", "Ink", "PolyLine", "Polygon", "Stamp", "Text", "FileAttachment"]
        return types.contains(annot.subtype) && !annot.flags.contains(.locked)
    }

    static func grabs(_ hit: PageHit, editor: DocumentEditor) -> Bool {
        let pointer = editor.pointer
        if !pointer.selection.isEmpty, pointer.selection.allSatisfy(movable) { return pointer.holds(hit) }
        return editor.tool === pointer && annotation(at: hit).map { $0.subtype == "Text" && $0.popup != nil } ?? false
    }

    static func outline(_ annot: Annot, zoom: CGFloat, in context: CGContext) {
        let markup = ["Highlight", "Underline", "StrikeOut", "Squiggly"].contains(annot.subtype) && !annot.quads.isEmpty
        context.saveGState()
        context.setShouldAntialias(false)
        context.setLineWidth(1 / zoom)
        context.setStrokeColor(markup ? _tint : (annot.stroke ?? annot.fill)?.with(alpha: 255).cg ?? _tint)
        context.setLineDash(phase: 0, lengths: markup ? [4, 4] : [5, 3])
        context.addRects(markup ? annot.quads.map(\.bounds) : [annot.rect.insetBy(dx: -3, dy: -3)])
        context.strokePath()
        context.restoreGState()
    }

    static func frame(_ outer: CGRect, handles: [FrameHandle], zoom: CGFloat, in context: CGContext) {
        context.saveGState()
        context.setLineWidth(1 / zoom)
        context.setStrokeColor(UIColor.white.cgColor)
        context.stroke(outer)
        context.setStrokeColor(_tint)
        context.setLineDash(phase: 0, lengths: [4 / zoom, 4 / zoom])
        context.stroke(outer)
        context.restoreGState()
        handles.forEach { knob(at: $0.point(on: outer), square: true, zoom: zoom, in: context) }
    }

    static func knob(at point: CGPoint, square: Bool, zoom: CGFloat, in context: CGContext) {
        let unit = 1 / zoom
        let box = CGRect(x: point.x - 6 * unit, y: point.y - 6 * unit, width: 12 * unit, height: 12 * unit)
        let path = square ? CGPath(roundedRect: box, cornerWidth: 1.5 * unit, cornerHeight: 1.5 * unit, transform: nil) : CGPath(ellipseIn: box, transform: nil)
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -2), blur: 4, color: UIColor(white: 0, alpha: 0.2).cgColor)
        context.setFillColor(_handle)
        context.addPath(path)
        context.fillPath()
        context.restoreGState()
        context.saveGState()
        context.setFillColor(UIColor.white.cgColor)
        context.addPath(square ? CGPath(rect: box.insetBy(dx: 2 * unit, dy: 2 * unit), transform: nil) : CGPath(ellipseIn: box.insetBy(dx: 2 * unit, dy: 2 * unit), transform: nil))
        context.fillPath()
        context.restoreGState()
    }

    private static let _tint = CGColor(srgbRed: 30 / 255, green: 145 / 255, blue: 250 / 255, alpha: 1)
    private static let _handle = CGColor(srgbRed: 56 / 255, green: 181 / 255, blue: 1, alpha: 1)

    private static func _hits(_ annot: Annot, _ hit: PageHit, padded: Bool) -> Bool {
        let r = radius / hit.zoom
        let point = hit.point
        let rect = annot.rect
        let width = annot.borderWidth
        switch annot.subtype {
        case "Highlight", "Underline", "StrikeOut", "Squiggly":
            return annot.quads.contains { $0.bounds.contains(point) }
        case "Square", "Circle":
            return _shape(annot, point, r: r)
        case "Ink":
            return annot.ink.contains { path in zip(path, path.dropFirst()).contains { _near(point, $0, $1, r + width / 2) } }
        case "PolyLine", "Polygon", "Line":
            let points = annot.subtype == "Line" ? annot.line.map { [$0.start, $0.end] } ?? [] : annot.vertices
            let closing = annot.subtype == "Polygon" && points.count > 2 ? [(points[points.count - 1], points[0])] : []
            if (Array(zip(points, points.dropFirst())) + closing).contains(where: { _band(point, $0, $1, r + width / 2) }) { return true }
            guard annot.subtype == "Polygon", (annot.fill?.a ?? 0) > 0 else { return false }
            let path = CGMutablePath()
            path.addLines(between: points)
            path.closeSubpath()
            return path.contains(point)
        case "FreeText":
            let t = r + width / 2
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
