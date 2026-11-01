import AppKit
import PDFKit

extension PDFAnnotation {
    var strokes: [[CGPoint]] {
        let origin = bounds.origin
        return (paths ?? []).map { path in
            var points: [CGPoint] = []
            var associated = [CGPoint](repeating: .zero, count: 3)
            for index in 0 ..< path.elementCount {
                switch path.element(at: index, associatedPoints: &associated) {
                case .moveTo, .lineTo: points.append(associated[0])
                case .cubicCurveTo: points.append(associated[2])
                case .quadraticCurveTo: points.append(associated[1])
                default: break
                }
            }
            return points.map { CGPoint(x: $0.x + origin.x, y: $0.y + origin.y) }
        }
    }

    func setStrokes(_ strokes: [[CGPoint]]) {
        let pad = (border?.lineWidth ?? 1) / 2 + 1
        let box = Geometry.box(strokes.flatMap(\.self)).insetBy(dx: -pad, dy: -pad)
        for path in paths ?? [] {
            remove(path)
        }
        bounds = box
        for stroke in strokes where !stroke.isEmpty {
            let path = NSBezierPath()
            path.move(to: CGPoint(x: stroke[0].x - box.minX, y: stroke[0].y - box.minY))
            for point in stroke.dropFirst() {
                path.line(to: CGPoint(x: point.x - box.minX, y: point.y - box.minY))
            }
            add(path)
        }
    }

    var quadRects: [CGRect] {
        let origin = bounds.origin
        let points = (quadrilateralPoints ?? []).map(\.pointValue)
        return stride(from: 0, to: points.count - points.count % 4, by: 4).map {
            Geometry.box(points[$0 ..< $0 + 4].map { CGPoint(x: $0.x + origin.x, y: $0.y + origin.y) })
        }
    }

    func setQuadRects(_ rects: [CGRect]) {
        let box = rects.reduce(CGRect.null) { $0.union($1) }
        bounds = box
        quadrilateralPoints = rects.flatMap { rect in
            [
                CGPoint(x: rect.minX, y: rect.maxY),
                CGPoint(x: rect.maxX, y: rect.maxY),
                CGPoint(x: rect.minX, y: rect.minY),
                CGPoint(x: rect.maxX, y: rect.minY)
            ]
            .map { NSValue(point: CGPoint(x: $0.x - box.minX, y: $0.y - box.minY)) }
        }
    }
}

enum Geometry {
    static func box(_ points: [CGPoint]) -> CGRect {
        guard let first = points.first else { return .zero }
        return points.dropFirst().reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
    }

    static func merge(_ rects: [CGRect]) -> [CGRect] {
        var merged: [CGRect] = []
        for rect in rects.sorted(by: { $0.minX < $1.minX }) {
            if let index = merged.firstIndex(where: { _sameLine($0, rect) && $0.maxX >= rect.minX - 0.5 }) {
                merged[index] = merged[index].union(rect)
            } else {
                merged.append(rect)
            }
        }
        return merged.sorted { $0.midY != $1.midY ? $0.midY > $1.midY : $0.minX < $1.minX }
    }

    static func overlaps(_ a: [CGRect], _ b: [CGRect]) -> Bool {
        a.contains { rect in b.contains { _sameLine($0, rect) && $0.intersects(rect.insetBy(dx: -0.5, dy: 0)) } }
    }

    static func cut(_ strokes: [[CGPoint]], at center: CGPoint, radius: CGFloat) -> [[CGPoint]] {
        var result: [[CGPoint]] = []
        for stroke in strokes {
            if stroke.count == 1 {
                if _distance(stroke[0], center) > radius { result.append(stroke) }
                continue
            }
            var current: [CGPoint] = []
            for (p, q) in zip(stroke, stroke.dropFirst()) {
                guard let (a, b) = _inside(p, q, center, radius) else {
                    if current.isEmpty { current = [p] }
                    current.append(q)
                    continue
                }
                if a > 0 {
                    if current.isEmpty { current = [p] }
                    current.append(_lerp(p, q, a))
                }
                if current.count > 1 { result.append(current) }
                current = b < 1 ? [_lerp(p, q, b), q] : []
            }
            if current.count > 1 { result.append(current) }
        }
        return result
    }

    static func hits(_ strokes: [[CGPoint]], at center: CGPoint, radius: CGFloat) -> Bool {
        strokes.contains { stroke in
            stroke.count == 1 ? _distance(stroke[0], center) <= radius : zip(stroke, stroke.dropFirst()).contains { _inside(
                $0,
                $1,
                center,
                radius
            ) != nil }
        }
    }

    private static func _sameLine(_ a: CGRect, _ b: CGRect) -> Bool {
        let overlap = min(a.maxY, b.maxY) - max(a.minY, b.minY)
        return overlap >= min(a.height, b.height) / 2
    }

    private static func _inside(_ p: CGPoint, _ q: CGPoint, _ c: CGPoint, _ r: CGFloat) -> (CGFloat, CGFloat)? {
        let d = CGPoint(x: q.x - p.x, y: q.y - p.y)
        let f = CGPoint(x: p.x - c.x, y: p.y - c.y)
        let a = d.x * d.x + d.y * d.y
        let c2 = f.x * f.x + f.y * f.y - r * r
        guard a > 0 else { return c2 <= 0 ? (0, 1) : nil }
        let b = 2 * (f.x * d.x + f.y * d.y)
        let disc = b * b - 4 * a * c2
        guard disc >= 0 else { return nil }
        let root = disc.squareRoot()
        let lo = max((-b - root) / (2 * a), 0)
        let hi = min((-b + root) / (2 * a), 1)
        return lo < hi ? (lo, hi) : nil
    }

    private static func _lerp(_ p: CGPoint, _ q: CGPoint, _ t: CGFloat) -> CGPoint {
        CGPoint(x: p.x + (q.x - p.x) * t, y: p.y + (q.y - p.y) * t)
    }

    private static func _distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }
}
