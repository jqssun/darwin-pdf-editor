import CoreGraphics

enum FrameHandle: CaseIterable {
    case minXMinY, midXMinY, maxXMinY, maxXMidY, maxXMaxY, midXMaxY, minXMaxY, minXMidY

    static func at(_ point: CGPoint, around frame: CGRect, zoom: CGFloat, among handles: [FrameHandle] = allCases) -> FrameHandle? {
        handles.first { $0.rect(around: frame, zoom: zoom).insetBy(dx: -2 / zoom, dy: -2 / zoom).contains(point) }
    }

    static func draw(around frame: CGRect, zoom: CGFloat, in context: CGContext, handles: [FrameHandle] = allCases, outline: Bool = true) {
        _style(zoom, context)
        if outline { context.stroke(frame) }
        for handle in handles {
            let rect = handle.rect(around: frame, zoom: zoom)
            context.fill(rect)
            context.stroke(rect)
        }
    }

    static func drawKnob(at point: CGPoint, from edge: CGPoint, zoom: CGFloat, in context: CGContext) {
        _style(zoom, context)
        context.strokeLineSegments(between: [edge, point])
        let dot = CGRect(x: point.x - 4 / zoom, y: point.y - 4 / zoom, width: 8 / zoom, height: 8 / zoom)
        context.fillEllipse(in: dot)
        context.strokeEllipse(in: dot)
    }

    private static func _style(_ zoom: CGFloat, _ context: CGContext) {
        context.setStrokeColor(PlatformColor.accent.cgColor)
        context.setFillColor(PlatformColor.white.cgColor)
        context.setLineWidth(1 / zoom)
    }

    func point(on frame: CGRect) -> CGPoint {
        let x = switch self {
        case .minXMinY, .minXMidY, .minXMaxY: frame.minX
        case .midXMinY, .midXMaxY: frame.midX
        case .maxXMinY, .maxXMidY, .maxXMaxY: frame.maxX
        }
        let y = switch self {
        case .minXMinY, .midXMinY, .maxXMinY: frame.minY
        case .minXMidY, .maxXMidY: frame.midY
        case .minXMaxY, .midXMaxY, .maxXMaxY: frame.maxY
        }
        return CGPoint(x: x, y: y)
    }

    func rect(around frame: CGRect, zoom: CGFloat) -> CGRect {
        let size = 7 / zoom
        let spot = point(on: frame)
        return CGRect(x: spot.x - size / 2, y: spot.y - size / 2, width: size, height: size)
    }

    var isCorner: Bool {
        [.minXMinY, .maxXMinY, .maxXMaxY, .minXMaxY].contains(self)
    }

    func opposite(in frame: CGRect) -> CGPoint {
        let spot = point(on: frame)
        return CGPoint(x: frame.midX * 2 - spot.x, y: frame.midY * 2 - spot.y)
    }

    func resize(_ frame: CGRect, to point: CGPoint) -> CGRect {
        var minX = frame.minX, maxX = frame.maxX, minY = frame.minY, maxY = frame.maxY
        switch self {
        case .minXMinY, .minXMidY, .minXMaxY: minX = point.x
        case .maxXMinY, .maxXMidY, .maxXMaxY: maxX = point.x
        default: break
        }
        switch self {
        case .minXMinY, .midXMinY, .maxXMinY: minY = point.y
        case .minXMaxY, .midXMaxY, .maxXMaxY: maxY = point.y
        default: break
        }
        return CGRect(x: min(minX, maxX), y: min(minY, maxY), width: max(abs(maxX - minX), 1), height: max(abs(maxY - minY), 1))
    }

    func resizeKeepingAspect(_ frame: CGRect, to point: CGPoint) -> CGRect {
        let free = resize(frame, to: point)
        guard frame.width > 0, frame.height > 0, ![.midXMinY, .maxXMidY, .midXMaxY, .minXMidY].contains(self) else { return free }
        let scale = max(free.width / frame.width, free.height / frame.height)
        let size = CGSize(width: frame.width * scale, height: frame.height * scale)
        let x = [.minXMinY, .minXMaxY].contains(self) ? frame.maxX - size.width : frame.minX
        let y = [.minXMinY, .maxXMinY].contains(self) ? frame.maxY - size.height : frame.minY
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }
}

struct FrameDrag {
    let original: CGRect
    let start: CGPoint
    let handle: FrameHandle?

    init(_ original: CGRect, start: CGPoint, handle: FrameHandle? = nil) {
        self.original = original
        self.start = start
        self.handle = handle
    }

    init?(_ frame: CGRect, at point: CGPoint, zoom: CGFloat) {
        if let handle = FrameHandle.at(point, around: frame, zoom: zoom) {
            self.init(frame, start: point, handle: handle)
        } else if frame.contains(point) {
            self.init(frame, start: point)
        } else {
            return nil
        }
    }

    var name: String {
        handle == nil ? String(localized: "Move") : String(localized: "Resize")
    }

    func resize(to point: CGPoint, ratio: CGFloat?, centered: Bool) -> CGRect {
        guard let handle else { return original }
        let spot = handle.point(on: original)
        let horizontal = spot.y == original.midY, vertical = spot.x == original.midX
        let center = CGPoint(x: original.midX, y: original.midY)
        let base = centered ? center : handle.opposite(in: original)
        var step = CGVector(dx: point.x - base.x, dy: point.y - base.y)
        if let ratio { step = Self._snap(step, ratio: ratio, ignoreWidth: vertical, ignoreHeight: horizontal) }
        let tip = CGPoint(x: base.x + step.dx, y: base.y + step.dy)
        let other = centered ? CGPoint(x: center.x - step.dx, y: center.y - step.dy) : base
        if horizontal {
            let width = max(abs(tip.x - other.x), 1)
            let height = ratio.map { width / $0 } ?? original.height
            return CGRect(x: min(tip.x, other.x), y: ratio == nil ? original.minY : center.y - height / 2, width: width, height: height)
        }
        if vertical {
            let height = max(abs(tip.y - other.y), 1)
            let width = ratio.map { height * $0 } ?? original.width
            return CGRect(x: ratio == nil ? original.minX : center.x - width / 2, y: min(tip.y, other.y), width: width, height: height)
        }
        let rect = CGRect(corners: other, tip)
        return CGRect(origin: rect.origin, size: CGSize(width: max(rect.width, 1), height: max(rect.height, 1)))
    }

    func resize(_ aspect: (locked: Bool, ratio: CGFloat?), to point: CGPoint, flags: KeyModifiers) -> CGRect {
        let natural = aspect.ratio ?? original.width / max(original.height, 1)
        return resize(to: point, ratio: flags.contains(.shift) != aspect.locked ? natural : nil, centered: flags.contains(.option))
    }

    func flips(to point: CGPoint, centered: Bool) -> (x: Bool, y: Bool) {
        guard let handle else { return (false, false) }
        let spot = handle.rect(around: original, zoom: 1)
        let base = centered ? CGPoint(x: original.midX, y: original.midY) : handle.opposite(in: original)
        let crossed = { (from: CGFloat, to: CGFloat, anchor: CGFloat) in from != anchor && (from - anchor) * (to - anchor) < 0 }
        return (crossed(spot.midX, point.x, base.x), crossed(spot.midY, point.y, base.y))
    }

    func corner(at point: CGPoint) -> FrameHandle {
        guard let handle, handle.isCorner else { return handle ?? .minXMinY }
        let anchor = handle.opposite(in: original)
        return point.x >= anchor.x ? point.y >= anchor.y ? .maxXMaxY : .maxXMinY : point.y >= anchor.y ? .minXMaxY : .minXMinY
    }

    private static func _snap(_ step: CGVector, ratio: CGFloat, ignoreWidth: Bool, ignoreHeight: Bool) -> CGVector {
        let length = hypot(ignoreWidth ? step.dy * ratio : step.dx, ignoreHeight ? step.dx / ratio : step.dy)
        let diagonal = CGVector(dx: ratio * _sign(step.dx), dy: _sign(step.dy))
        let norm = hypot(diagonal.dx, diagonal.dy)
        return norm > 0 ? CGVector(dx: length * diagonal.dx / norm, dy: length * diagonal.dy / norm) : .zero
    }

    private static func _sign(_ value: CGFloat) -> CGFloat {
        value > 0 ? 1 : value < 0 ? -1 : 0
    }

    func frame(at point: CGPoint, keepingAspect: Bool = false) -> CGRect {
        guard let handle else { return original.offsetBy(dx: point.x - start.x, dy: point.y - start.y) }
        return keepingAspect ? handle.resizeKeepingAspect(original, to: point) : handle.resize(original, to: point)
    }
}

struct FrameSnap {
    let targets: [CGRect]

    func offset(_ frame: CGRect, slack: CGFloat) -> CGVector {
        _offset(frame.xs, frame.ys, slack)
    }

    func offset(_ point: CGPoint, slack: CGFloat) -> CGVector {
        _offset([point.x], [point.y], slack)
    }

    func guides(_ frame: CGRect) -> [(CGPoint, CGPoint)] {
        targets.flatMap { target in
            let span = frame.union(target)
            let xs = target.xs.filter { x in frame.xs.contains { abs($0 - x) < 0.01 } }
            let ys = target.ys.filter { y in frame.ys.contains { abs($0 - y) < 0.01 } }
            return xs.map { (CGPoint(x: $0, y: span.minY), CGPoint(x: $0, y: span.maxY)) }
                + ys.map { (CGPoint(x: span.minX, y: $0), CGPoint(x: span.maxX, y: $0)) }
        }
    }

    static func draw(_ guides: [(CGPoint, CGPoint)], zoom: CGFloat, in context: CGContext) {
        guard !guides.isEmpty else { return }
        context.saveGState()
        context.setStrokeColor(PlatformColor.systemRed.cgColor)
        context.setLineWidth(1 / zoom)
        context.strokeLineSegments(between: guides.flatMap { [$0.0, $0.1] })
        context.restoreGState()
    }

    private func _offset(_ xs: [CGFloat], _ ys: [CGFloat], _ slack: CGFloat) -> CGVector {
        CGVector(dx: Self._pull(xs, targets.flatMap(\.xs), slack), dy: Self._pull(ys, targets.flatMap(\.ys), slack))
    }

    private static func _pull(_ values: [CGFloat], _ lines: [CGFloat], _ slack: CGFloat) -> CGFloat {
        var best: CGFloat = 0
        var gap = slack
        for value in values {
            for line in lines where abs(line - value) < gap {
                gap = abs(line - value)
                best = line - value
            }
        }
        return best
    }
}

private extension CGRect {
    var xs: [CGFloat] {
        [minX, midX, maxX]
    }

    var ys: [CGFloat] {
        [minY, midY, maxY]
    }
}

extension FrameHandle {
    @MainActor
    func cursor(on page: Page) -> Cursor {
        let spot = point(on: CGRect(x: -1, y: -1, width: 2, height: 2))
        let geometry = PageGeometry(page: page, zoom: 1)
        let tip = geometry.viewPoint(spot)
        let origin = geometry.viewPoint(.zero)
        return .resize(along: CGVector(dx: tip.x - origin.x, dy: tip.y - origin.y))
    }
}

extension CGVector {
    var sector: Int {
        (Int((atan2(dy, dx) / (.pi / 4)).rounded()) % 4 + 4) % 4
    }
}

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
#endif
