#if os(macOS)
import AppKit

extension NSCursor {
    static func resize(along axis: CGVector) -> Cursor {
        let sector = axis.sector
        if #available(macOS 15, *) {
            let positions: [FrameResizePosition] = [.right, .bottomRight, .bottom, .topRight]
            return .frameResize(position: positions[sector], directions: .all)
        }
        return sector == 2 ? .resizeUpDown : .resizeLeftRight
    }
}

@MainActor
struct SelectionChrome {
    var outset: CGFloat {
        0
    }

    var reach: CGFloat {
        9 * 1.25
    }

    func outer(_ annotation: Annot, zoom: CGFloat) -> CGRect {
        annotation.selectionFrame
    }

    func grips(_ handle: FrameHandle, on frame: CGRect, at point: CGPoint, zoom: CGFloat, reach: CGFloat) -> Bool {
        let spot = handle.rect(around: frame, zoom: zoom)
        return CGPoint(x: spot.midX, y: spot.midY).distance(to: point) <= reach
    }

    func grip(_ point: CGPoint, drag: FrameDrag) -> CGPoint {
        point
    }

    func outline(_ annotation: Annot, zoom: CGFloat, in context: CGContext) -> Bool {
        false
    }

    func frame(_ frame: CGRect, handles: [FrameHandle], zoom: CGFloat, in context: CGContext) {
        FrameHandle.draw(around: frame, zoom: zoom, in: context, handles: handles)
    }

    func knob(at point: CGPoint, zoom: CGFloat, in context: CGContext) {
        FrameHandle.draw(around: CGRect(origin: point, size: .zero), zoom: zoom, in: context, handles: [.minXMinY], outline: false)
    }
}
#endif
