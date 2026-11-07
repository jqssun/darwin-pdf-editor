import CoreGraphics

extension Annot {
    @MainActor
    var strokes: [[InkPoint]] {
        get {
            let base = borderWidth
            let factors = custom(PrivateKey.widths)?.array?.map { store.resolve($0).numbers ?? [] } ?? []
            return ink.enumerated().map { row, path in
                let widths = factors.indices.contains(row) ? factors[row] : []
                return path.enumerated().map { index, point in
                    InkPoint(point: point, width: base * (widths.indices.contains(index) ? widths[index] : 1))
                }
            }
        }
        nonmutating set {
            let strokes = newValue.filter { !$0.isEmpty }
            let base = borderWidth
            let points = strokes.flatMap(\.self)
            let pad = (points.map(\.width).max() ?? base) / 2 + 1
            rect = CGRect(bounding: points.map(\.point)).insetBy(dx: -pad, dy: -pad)
            ink = strokes.map { $0.map(\.point) }
            path = []
            let factors = strokes.map { $0.map { base > 0 ? $0.width / base : 1 } }
            setCustom(PrivateKey.widths, factors.joined().allSatisfy { abs($0 - 1) < 0.001 } ? nil : .array(factors.map { .numbers($0) }))
            // AKExtras.fresh
            if var model = akRotatable {
                model.rectangle = CGRect(bounding: points.map(\.point))
                AKExtras.place(model, on: self)
            }
        }
    }

    var path: [[CGPoint]] {
        get { store.array(dict["Path"]).map { Self._pairs(store.resolve($0).numbers ?? []) } }
        nonmutating set { self["Path"] = newValue.isEmpty ? nil : .array(newValue.map { .numbers($0.flatMap { [$0.x, $0.y] }) }) }
    }

    var points: [CGPoint] {
        let path = path
        return path.isEmpty ? vertices : path.flatMap(\.self)
    }

    func outline(closed: Bool) -> CGPath? {
        let path = path
        guard let first = path.first?.first else { return nil }
        let out = CGMutablePath()
        out.move(to: first)
        for segment in path.dropFirst() {
            if segment.count == 3 {
                out.addCurve(to: segment[2], control1: segment[0], control2: segment[1])
            } else if let point = segment.first {
                out.addLine(to: point)
            }
        }
        if closed { out.closeSubpath() }
        return out
    }

    var callout: [CGPoint] {
        get { Self._pairs(value("CL").numbers ?? []) }
        nonmutating set { self["CL"] = newValue.isEmpty ? nil : .numbers(newValue.flatMap { [$0.x, $0.y] }) }
    }

    @MainActor
    var inner: CGRect {
        get {
            let box = akFrame
            let d = _inset(box)
            return CGRect(x: box.minX + d[0], y: box.minY + d[3], width: box.width - d[0] - d[2], height: box.height - d[1] - d[3])
        }
        nonmutating set {
            if var model = akRotatable, let kind = model.kind {
                let pre = kind.border(width: model.strokeWidth)
                model.rectangle = newValue.insetBy(dx: pre, dy: pre)
                return AKExtras.place(model, on: self)
            }
            let d = _inset(rect)
            rect = CGRect(
                x: newValue.minX - d[0],
                y: newValue.minY - d[3],
                width: newValue.width + d[0] + d[2],
                height: newValue.height + d[1] + d[3]
            )
        }
    }

    private func _inset(_ box: CGRect) -> [Double] {
        guard let d = value("RD").numbers, d.count == 4, d[0] + d[2] < box.width, d[1] + d[3] < box.height else { return [0, 0, 0, 0] }
        return d
    }

    private static func _pairs(_ values: [Double]) -> [CGPoint] {
        stride(from: 0, to: values.count - 1, by: 2).map { CGPoint(x: values[$0], y: values[$0 + 1]) }
    }
}

enum Geometry {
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

    static func contained(_ a: [CGRect], in b: [CGRect]) -> Bool {
        let lines = merge(b)
        return a.allSatisfy { rect in lines.contains { _sameLine($0, rect) && $0.insetBy(dx: -0.5, dy: -0.5).contains(rect) } }
    }

    static func cut(_ strokes: [[InkPoint]], at center: CGPoint, radius: CGFloat) -> [[InkPoint]] {
        var result: [[InkPoint]] = []
        for stroke in strokes {
            if stroke.count == 1 {
                if stroke[0].point.distance(to: center) > radius { result.append(stroke) }
                continue
            }
            var current: [InkPoint] = []
            for (p, q) in zip(stroke, stroke.dropFirst()) {
                guard let (a, b) = _inside(p.point, q.point, center, radius) else {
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

    static func hits(_ strokes: [[InkPoint]], at center: CGPoint, radius: CGFloat) -> Bool {
        strokes.contains { stroke in
            stroke.count == 1 ? stroke[0].point.distance(to: center) <= radius : zip(stroke, stroke.dropFirst()).contains {
                _inside($0.point, $1.point, center, radius) != nil
            }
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

    private static func _lerp(_ p: InkPoint, _ q: InkPoint, _ t: CGFloat) -> InkPoint {
        InkPoint(x: p.x + (q.x - p.x) * t, y: p.y + (q.y - p.y) * t, width: p.width + (q.width - p.width) * t)
    }
}
