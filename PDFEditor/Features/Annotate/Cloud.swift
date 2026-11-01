import CoreGraphics

enum Cloud {
    static let intensity = 2.0
    private static let sweep = 33.5 * CGFloat.pi / 180
    private static let tail = CGFloat.pi / 18

    private static func _radius(width: CGFloat, intensity: Double, ellipse: Bool) -> CGFloat {
        width / 2 + CGFloat(intensity) * (ellipse ? 4.75 : 4)
    }

    static func margin(width: CGFloat, intensity: Double?, ellipse: Bool) -> CGFloat {
        intensity.map { width / 2 + _radius(width: width, intensity: $0, ellipse: ellipse) } ?? 0
    }

    static func outline(_ inner: CGRect, ellipse: Bool, width: CGFloat, intensity: Double?) -> CGPath {
        let rect = inner.insetBy(dx: width / 2, dy: width / 2)
        let plain = ellipse ? CGPath(ellipseIn: rect, transform: nil) : CGPath(rect: rect, transform: nil)
        guard let intensity, !rect.isEmpty else { return plain }
        let r = _radius(width: width, intensity: intensity, ellipse: ellipse)
        return _polygon(ellipse ? _ellipse(rect, radius: r) : _corners(rect), radius: r) ?? plain
    }

    static func polygon(_ vertices: [CGPoint], closed: Bool, width: CGFloat, intensity: Double?) -> CGPath {
        let plain = CGMutablePath()
        plain.addLines(between: vertices)
        if closed { plain.closeSubpath() }
        guard let intensity else { return plain }
        let r = _radius(width: width, intensity: intensity, ellipse: false)
        return (closed ? _polygon(vertices, radius: r) : _polyline(vertices, radius: r)) ?? plain
    }

    static func frame(_ vertices: [CGPoint], width: CGFloat, intensity: Double?) -> CGRect {
        let pad = width / 2 + (intensity.map { _radius(width: width, intensity: $0, ellipse: false) } ?? 0)
        return Geometry.box(vertices).insetBy(dx: -pad, dy: -pad)
    }

    private static func _polygon(_ vertices: [CGPoint], radius: CGFloat) -> CGPath? {
        guard vertices.count >= 3, radius > 0 else { return nil }
        let ring = _clockwise(vertices) ? vertices : vertices.reversed()
        var scallops = Scallops(radius: radius)
        for (index, start) in ring.enumerated() {
            scallops.edge(start, ring[(index + 1) % ring.count])
        }
        scallops.close(ring[0], ring[1])
        return scallops.path
    }

    private static func _polyline(_ vertices: [CGPoint], radius: CGFloat) -> CGPath? {
        guard vertices.count >= 2, radius > 0 else { return nil }
        let line = _clockwise(vertices) ? vertices : vertices.reversed()
        var scallops = Scallops(radius: radius)
        scallops.meet = CGPoint(x: -radius * cos(tail), y: radius * sin(tail)).applying(_frame(line[0], line[1]).1)
        for (start, end) in zip(line, line.dropFirst()) {
            scallops.edge(start, end)
        }
        return scallops.path
    }

    private static func _clockwise(_ vertices: [CGPoint]) -> Bool {
        zip(vertices, vertices.dropFirst() + vertices.prefix(1)).reduce(0) { $0 + $1.0.x * $1.1.y - $1.1.x * $1.0.y } < 0
    }

    private struct Scallops {
        let radius: CGFloat
        let step: CGFloat
        let path = CGMutablePath()
        var meet: CGPoint?

        init(radius: CGFloat) {
            self.radius = radius
            step = 2 * radius * cos(sweep)
        }

        mutating func edge(_ a: CGPoint, _ b: CGPoint) {
            let (length, frame) = _frame(a, b)
            let count = Int(length / step)
            let rest = length - CGFloat(count) * step
            let half = rest / 2
            let join = acos(half / radius)
            var end = tail
            var back: CGFloat? = join
            if rest < radius {
                let near = acos(rest / radius)
                if join - near > tail {
                    end = near
                } else {
                    end = join
                    back = nil
                }
            }
            _arcs(count: count, end: end, back: back, frame: frame)
            meet = CGPoint(x: length - half, y: (radius * radius - half * half).squareRoot()).applying(frame)
        }

        func close(_ a: CGPoint, _ b: CGPoint) {
            let (length, frame) = _frame(a, b)
            let short = length < radius
            _arcs(count: 0, end: short ? acos(length / 2 / radius) : tail, back: short ? nil : sweep, frame: frame)
            path.closeSubpath()
        }

        private func _arcs(count: Int, end: CGFloat, back: CGFloat?, frame: CGAffineTransform) {
            func arc(_ x: CGFloat, _ from: CGFloat, _ to: CGFloat, clockwise: Bool) {
                path.addArc(
                    center: CGPoint(x: x, y: 0),
                    radius: radius,
                    startAngle: from,
                    endAngle: to,
                    clockwise: clockwise,
                    transform: frame
                )
            }
            func last(_ x: CGFloat, from: CGFloat) {
                arc(x, from, end, clockwise: true)
                if let back { arc(x, end, back, clockwise: false) }
            }
            if let local = meet?.applying(frame.inverted()) {
                let angle = atan2(local.y, local.x)
                guard count > 0 else { return last(0, from: angle) }
                arc(0, angle, tail, clockwise: true)
                arc(0, tail, sweep, clockwise: false)
            } else {
                let angle = count > 0 ? sweep : back ?? end
                path.move(to: CGPoint(x: radius * cos(angle), y: radius * sin(angle)), transform: frame)
                guard count > 0 else { return }
            }
            for index in 1 ..< count {
                arc(CGFloat(index) * step, .pi - sweep, tail, clockwise: true)
                arc(CGFloat(index) * step, tail, sweep, clockwise: false)
            }
            last(CGFloat(count) * step, from: .pi - sweep)
        }
    }

    private static func _frame(_ a: CGPoint, _ b: CGPoint) -> (CGFloat, CGAffineTransform) {
        (hypot(b.x - a.x, b.y - a.y), CGAffineTransform(translationX: a.x, y: a.y).rotated(by: atan2(b.y - a.y, b.x - a.x)))
    }

    private static func _corners(_ rect: CGRect) -> [CGPoint] {
        [
            CGPoint(x: rect.minX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.maxY),
            CGPoint(x: rect.minX, y: rect.maxY)
        ]
    }

    private static func _ellipse(_ rect: CGRect, radius r: CGFloat) -> [CGPoint] {
        let tall = rect.height.rounded() > rect.width.rounded()
        let frame = CGAffineTransform(translationX: rect.midX, y: rect.midY).rotated(by: tall ? .pi / 2 : 0)
        let a = (tall ? rect.height : rect.width) / 2
        let b = (tall ? rect.width : rect.height) / 2
        return _quarters(a, b, radius: r).map { $0.applying(frame) }
    }

    /// walks lower right quarter for vertices one bump apart
    private static func _quarters(_ a: CGFloat, _ b: CGFloat, radius r: CGFloat) -> [CGPoint] {
        let diamond = [CGPoint(x: a, y: 0), CGPoint(x: 0, y: -b), CGPoint(x: -a, y: 0), CGPoint(x: 0, y: b)]
        let step = 2 * r * cos(sweep)
        guard step * step < a * a + b * b, r / 2 <= a, r / 2 <= b else { return diamond }
        let degree = CGFloat.pi / 180
        var points = [CGPoint(x: a, y: 0)]
        var angle = 89 * degree
        var delta = -degree
        var forward = true
        repeat {
            let tangent = tan(angle)
            let u = (a * a * b * b / (b * b * tangent * tangent + a * a)).squareRoot()
            let point = CGPoint(x: tangent * u, y: -u)
            let last = points[points.count - 1]
            let gap = step * step - ((last.x - point.x) * (last.x - point.x) + (last.y - point.y) * (last.y - point.y))
            if abs(gap) < 1 || abs(delta) < degree / 4 {
                points.append(point)
                delta = -degree
                forward = true
            } else if (gap > 0) != forward {
                delta = -delta / 2
                forward.toggle()
            }
            angle += delta
        } while angle > 0
        guard points.count > 1 else {
            return diamond
        }
        let lower = points + points.reversed().map { CGPoint(x: -$0.x, y: $0.y) }
        return lower + lower[1 ..< lower.count - 1].reversed().map { CGPoint(x: $0.x, y: -$0.y) }
    }
}
