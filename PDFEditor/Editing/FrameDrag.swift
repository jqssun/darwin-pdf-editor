import AppKit

enum FrameHandle: CaseIterable {
    case minXMinY, midXMinY, maxXMinY, maxXMidY, maxXMaxY, midXMaxY, minXMaxY, minXMidY

    static func at(_ point: CGPoint, around frame: CGRect, zoom: CGFloat, among handles: [FrameHandle] = allCases) -> FrameHandle? {
        handles.first { $0.rect(around: frame, zoom: zoom).insetBy(dx: -2 / zoom, dy: -2 / zoom).contains(point) }
    }

    static func draw(around frame: CGRect, zoom: CGFloat, in context: CGContext, handles: [FrameHandle] = allCases) {
        _style(zoom, context)
        context.stroke(frame)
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
        context.setStrokeColor(NSColor.controlAccentColor.cgColor)
        context.setFillColor(NSColor.white.cgColor)
        context.setLineWidth(1 / zoom)
    }

    func rect(around frame: CGRect, zoom: CGFloat) -> CGRect {
        let size = 7 / zoom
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
        return CGRect(x: x - size / 2, y: y - size / 2, width: size, height: size)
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
        context.setStrokeColor(NSColor.systemRed.cgColor)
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

extension NSCursor {
    static func resize(along axis: CGVector) -> NSCursor {
        let sector = (Int((atan2(axis.dy, axis.dx) / (.pi / 4)).rounded()) % 4 + 4) % 4
        if #available(macOS 15, *) {
            let positions: [FrameResizePosition] = [.right, .bottomRight, .bottom, .topRight]
            return .frameResize(position: positions[sector], directions: .all)
        }
        return sector == 2 ? .resizeUpDown : .resizeLeftRight
    }
}
