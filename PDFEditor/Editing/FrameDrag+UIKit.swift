#if os(iOS)
import UIKit

@MainActor
struct SelectionChrome {
    private static let tint = CGColor(srgbRed: 30 / 255, green: 145 / 255, blue: 250 / 255, alpha: 1)
    private static let border = CGColor(srgbRed: 56 / 255, green: 181 / 255, blue: 1, alpha: 1)

    private(set) var outset: CGFloat = 5

    init() {}

    init(finger: Bool, idiom: UIUserInterfaceIdiom) {
        outset = !finger ? 5 : idiom == .pad ? 30 : 15
    }

    var reach: CGFloat {
        10
    }

    func outer(_ annotation: Annot, zoom: CGFloat) -> CGRect {
        let pad = annotation.isResizable ? outset / zoom : 0
        return annotation.selectionFrame.insetBy(dx: -pad, dy: -pad)
    }

    func grips(_ handle: FrameHandle, on frame: CGRect, at point: CGPoint, zoom: CGFloat, reach: CGFloat) -> Bool {
        let spot = handle.point(on: frame)
        return abs(spot.x - point.x) <= reach && abs(spot.y - point.y) <= reach
    }

    func grip(_ point: CGPoint, drag: FrameDrag) -> CGPoint {
        guard let handle = drag.handle else { return point }
        let spot = handle.point(on: drag.original)
        return CGPoint(x: point.x - drag.start.x + spot.x, y: point.y - drag.start.y + spot.y)
    }

    func outline(_ annotation: Annot, zoom: CGFloat, in context: CGContext) -> Bool {
        guard !TouchAnnotation.movable(annotation) else { return false }
        let markup = TouchAnnotation.markups.contains(annotation.subtype) && !annotation.quads.isEmpty
        context.saveGState()
        context.setShouldAntialias(false)
        context.setLineWidth(1 / zoom)
        context.setStrokeColor(markup ? Self.tint : (annotation.stroke ?? annotation.fill)?.with(alpha: 255).cg ?? Self.tint)
        context.setLineDash(phase: 0, lengths: markup ? [4, 4] : [5, 3])
        context.addRects(markup ? annotation.quads.map(\.bounds) : [annotation.rect.insetBy(dx: -3, dy: -3)])
        context.strokePath()
        context.restoreGState()
        return true
    }

    func frame(_ frame: CGRect, handles: [FrameHandle], zoom: CGFloat, in context: CGContext) {
        context.saveGState()
        context.setLineWidth(1 / zoom)
        context.setStrokeColor(UIColor.white.cgColor)
        context.stroke(frame)
        context.setStrokeColor(Self.tint)
        context.setLineDash(phase: 0, lengths: [4 / zoom, 4 / zoom])
        context.stroke(frame)
        context.restoreGState()
        handles.forEach { _knob(at: $0.point(on: frame), square: true, zoom: zoom, in: context) }
    }

    func knob(at point: CGPoint, zoom: CGFloat, in context: CGContext) {
        _knob(at: point, square: false, zoom: zoom, in: context)
    }

    private func _knob(at point: CGPoint, square: Bool, zoom: CGFloat, in context: CGContext) {
        let unit = 1 / zoom
        let box = CGRect(x: point.x - 6 * unit, y: point.y - 6 * unit, width: 12 * unit, height: 12 * unit)
        let path = square ? CGPath(roundedRect: box, cornerWidth: 1.5 * unit, cornerHeight: 1.5 * unit, transform: nil) : CGPath(ellipseIn: box, transform: nil)
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -2), blur: 4, color: UIColor(white: 0, alpha: 0.2).cgColor)
        context.setFillColor(Self.border)
        context.addPath(path)
        context.fillPath()
        context.restoreGState()
        context.saveGState()
        context.setFillColor(UIColor.white.cgColor)
        context.addPath(square ? CGPath(rect: box.insetBy(dx: 2 * unit, dy: 2 * unit), transform: nil) : CGPath(ellipseIn: box.insetBy(dx: 2 * unit, dy: 2 * unit), transform: nil))
        context.fillPath()
        context.restoreGState()
    }
}
#endif
