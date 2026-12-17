import CoreGraphics

struct BoxDrag {
    let page: Page
    let start: CGPoint
    private(set) var current: CGPoint
    private let _least: CGFloat

    init(_ hit: PageHit, least: CGFloat = 0) {
        page = hit.page
        start = hit.point.clamped(in: hit.page.cropBox)
        current = start
        _least = max(least, Self._slop(hit.zoom))
    }

    var moved: Bool {
        start != current
    }

    var bounds: CGRect {
        let box = CGRect(bounding: [start, current])
        return box.insetBy(dx: min(0, (box.width - _least) / 2), dy: min(0, (box.height - _least) / 2)).clamped(in: page.cropBox)
    }

    mutating func track(_ hit: PageHit, line: Bool = false) {
        guard hit.page == page else { return }
        current = _constrain(hit.point, shift: hit.event.modifierFlags.contains(.shift), line: line).clamped(in: page.cropBox)
    }

    func isClick(zoom: CGFloat) -> Bool {
        start.distance(to: current) < Self._slop(zoom)
    }

    func isFlat(zoom: CGFloat) -> Bool {
        min(abs(current.x - start.x), abs(current.y - start.y)) < Self._slop(zoom)
    }

    func centered(_ size: CGSize) -> CGRect {
        CGRect(x: start.x - size.width / 2, y: start.y - size.height / 2, width: size.width, height: size.height).clamped(in: page.cropBox)
    }

    private static func _slop(_ zoom: CGFloat) -> CGFloat {
        2 / zoom
    }

    private func _constrain(_ point: CGPoint, shift: Bool, line: Bool) -> CGPoint {
        guard shift else { return point }
        let dx = point.x - start.x, dy = point.y - start.y
        if line {
            let angle = (atan2(dy, dx) / (.pi / 4)).rounded() * (.pi / 4)
            let length = hypot(dx, dy)
            return CGPoint(x: start.x + length * cos(angle), y: start.y + length * sin(angle))
        }
        let side = max(abs(dx), abs(dy))
        return CGPoint(x: start.x + (dx < 0 ? -side : side), y: start.y + (dy < 0 ? -side : side))
    }
}
