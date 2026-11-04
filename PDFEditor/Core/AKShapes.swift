import CoreGraphics

extension AKAnnotation {
    var pointCount: Int {
        get { int("pointCount") }
        set { fields["pointCount"] = .int(newValue) }
    }

    var innerRadius: CGFloat {
        get { real("innerRadiusFactor") }
        set { fields["innerRadiusFactor"] = .real(newValue) }
    }

    var pointy: CGPoint {
        get { point("pointyBitPoint") ?? .zero }
        set { fields["pointyBitPoint"] = .point(newValue) }
    }

    var pointyWidth: CGFloat {
        get { real("pointyBitBaseWidthAngle") }
        set { fields["pointyBitBaseWidthAngle"] = .real(newValue) }
    }

    var cornerRadius: CGFloat {
        get { real("cornerRadius") }
        set { fields["cornerRadius"] = .real(newValue) }
    }

    var scale: CGFloat {
        real("originalModelBaseScaleFactor")
    }

    var arrow: AKArrowCurve? {
        guard kind == .arrow, let start = point("startPoint"), let end = point("endPoint") else { return nil }
        let mid = point("midPoint") ?? CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
        return AKArrowCurve(
            start: start,
            end: end,
            mid: mid,
            width: strokeWidth,
            style: int("arrowHeadStyle"),
            brush: int("brushStyle") != 0
        )
    }

    var extent: CGRect {
        kind?.isBubble == true ? rectangle.union(CGRect(origin: pointy, size: .zero)) : rectangle
    }

    var outline: CGPath? {
        let rect = rectangle
        guard let kind, kind.isShape, !rect.isNull, rect.width > 0, rect.height > 0 else { return nil }
        let path = CGMutablePath()
        switch kind {
        case .polygon:
            path.addLines(between: AKShapes.vertices(
                pointCount,
                in: rect,
                rotation: pointCount == 6 ? 30 : 0,
                flipped: flag("verticallyFlipped")
            ))
        case .star:
            path
                .addLines(between: zip(AKShapes.vertices(pointCount, in: rect, rotation: 0, flipped: false), starInner)
                    .flatMap { [$0, $1] })
        case .heart:
            AKShapes.heart(into: path, rect: rect, flipped: flag("verticallyFlipped"))
        case .triangle:
            let flipX = flag("horizontallyFlipped"), flipY = flag("verticallyFlipped")
            path.addLines(between: [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: 0.5, y: 1)].map {
                AKShapes.unit(CGPoint(x: flipX ? 1 - $0.x : $0.x, y: flipY ? 1 - $0.y : $0.y), in: rect)
            })
        case .speech:
            let (a, b) = speechBase(width: pointyWidth)
            let circle = AKShapes.circle(rect)
            let from = atan2(circle.to(b).y, circle.to(b).x), to = atan2(circle.to(a).y, circle.to(a).x)
            path.move(to: b)
            path.addArc(
                center: .zero,
                radius: rect.height / 2,
                startAngle: from,
                endAngle: abs(to - from) < 0.0005 ? from + -0.0005 : to,
                clockwise: false,
                transform: circle.from
            )
            path.addLine(to: pointy)
            path.addLine(to: b)
        case .thought:
            return thought(bubbles: true)
        default:
            return nil
        }
        path.closeSubpath()
        return path
    }

    var starInner: [CGPoint] {
        let rect = rectangle
        let f = 1 - innerRadius
        return AKShapes.vertices(
            pointCount,
            in: rect.insetBy(dx: f * rect.width * 0.5, dy: f * rect.height * 0.5),
            rotation: CGFloat(360 / max(pointCount, 1)) / 2,
            flipped: false
        )
    }

    func thought(bubbles: Bool) -> CGPath {
        let rect = rectangle
        let path = CGMutablePath()
        let map = CGAffineTransform(a: rect.width, b: 0, c: 0, d: rect.height, tx: rect.minX, ty: rect.minY)
        path.move(to: AKShapes.cloud[0], transform: map)
        for index in stride(from: 1, to: AKShapes.cloud.count, by: 3) {
            let p = AKShapes.cloud
            path.addCurve(to: p[index + 2], control1: p[index], control2: p[index + 1], transform: map)
        }
        path.closeSubpath()
        guard bubbles else { return path }
        let unit = CGPoint(x: (pointy.x - rect.minX) / rect.width, y: (pointy.y - rect.minY) / rect.height)
        let ray = CGPoint(x: unit.x - 0.5, y: unit.y - 0.5)
        let length = hypot(ray.x, ray.y)
        guard length > 0 else { return path }
        let u = CGPoint(x: ray.x / length, y: ray.y / length)
        let edge = CGPoint(x: 0.5 + 0.5 * u.x, y: 0.5 + 0.5 * u.y)
        let root = CGFloat(2).squareRoot()
        let reach = (length - 0.5) / (0.5 * root - 0.5) * (0.4 * root - 0.5)
        let large = CGPoint(x: edge.x + reach * u.x, y: edge.y + reach * u.y)
        let small = CGPoint(x: unit.x - 0.04 * root * u.x, y: unit.y - 0.04 * root * u.y)
        path.addEllipse(in: CGRect(x: large.x - 0.065, y: large.y - 0.055, width: 0.13, height: 0.11), transform: map)
        path.addEllipse(in: CGRect(x: small.x - 0.04, y: small.y - 0.04, width: 0.08, height: 0.08), transform: map)
        return path
    }

    func speechBase(width: CGFloat) -> (a: CGPoint, b: CGPoint) {
        let rect = rectangle
        let circle = AKShapes.circle(rect)
        let tip = circle.to(pointy)
        let phi = atan2(tip.y, tip.x)
        let half = width * .pi / 180 * 0.5
        let r = rect.height / 2
        return (
            CGPoint(x: r * cos(phi - half), y: r * sin(phi - half)).applying(circle.from),
            CGPoint(x: r * cos(phi + half), y: r * sin(phi + half)).applying(circle.from)
        )
    }
}

enum AKShapes {
    static let polygonRange = 3 ... 12
    static let starRange = 3 ... 20
    static let handleFactor = 0.7071067811865476

    static let cloud: [CGPoint] = [
        (0.30244827, 0.01343505), (0.35887423, -0.00959289), (0.42427887, 0.00619094), (0.47937859, 0.04929641),
        (0.53032459, 0.00214956), (0.59395242, -0.01865431), (0.652297, 0), (0.71073129, 0.01868303), (0.7508165, 0.07273387),
        (0.76546521, 0.14101983), (0.83514999, 0.13778761), (0.89767936, 0.16238721), (0.93065127, 0.21400945),
        (0.9636971, 0.26574732), (0.95984616, 0.33276261), (0.9270475, 0.39417562), (0.98279027, 0.436392), (1, 0.49515658),
        (1, 0.55554747), (0.99918663, 0.61594457), (0.95336502, 0.66440709), (0.88878699, 0.69017171), (0.90457535, 0.75805935),
        (0.89117571, 0.82360221), (0.84620553, 0.86454625), (0.80122828, 0.90549673), (0.7345451, 0.9130876),
        (0.66813488, 0.89126836), (0.63656157, 0.95307559), (0.5838518, 0.99421009), (0.5227851, 0.99653725),
        (0.46172753, 0.99886408), (0.40591285, 0.9615682), (0.36877061, 0.90239532), (0.3045019, 0.9293305),
        (0.23732643, 0.92697529), (0.18866412, 0.88952898), (0.14002093, 0.85209719), (0.12074766, 0.78785582),
        (0.13033697, 0.71889516), (0.06360102, 0.69813851), (0.01336473, 0.65341583), (0, 0.59381692), (-0.01339382, 0.53408908),
        (0.01328839, 0.47315176), (0.06520553, 0.42680233), (0.02695239, 0.36813353), (0.01654879, 0.30199402),
        (0.04470275, 0.24796491), (0.07287601, 0.19389922), (0.13305774, 0.16448633), (0.20298753, 0.16251968),
        (0.2105341, 0.094648), (0.24368711, 0.04628048), (0.30244827, 0.01343505)
    ].map { CGPoint(x: $0.0, y: $0.1) }

    static func circle(_ rect: CGRect) -> (from: CGAffineTransform, to: (CGPoint) -> CGPoint) {
        let sx = rect.height > 0 ? rect.width / rect.height : 1
        let from = CGAffineTransform(a: sx, b: 0, c: 0, d: 1, tx: rect.midX, ty: rect.midY)
        return (from, { CGPoint(x: ($0.x - rect.midX) / sx, y: $0.y - rect.midY) })
    }

    static func vertices(_ count: Int, in rect: CGRect, rotation: CGFloat, flipped: Bool) -> [CGPoint] {
        guard count > 0 else { return [] }
        let r = rect.height / 2
        let step = 360 / CGFloat(count)
        let from = circle(rect).from
        var angle = rotation
        return (0 ..< count).map { _ in
            let radians = angle * .pi / 180 + .pi / 2
            angle = step + angle
            return CGPoint(x: r * cos(radians), y: flipped ? -(r * sin(radians)) : r * sin(radians)).applying(from)
        }
    }

    static func unit(_ point: CGPoint, in rect: CGRect) -> CGPoint {
        CGPoint(x: rect.minX + point.x * rect.width, y: rect.minY + point.y * rect.height)
    }

    static func heart(into path: CGMutablePath, rect: CGRect, flipped: Bool) {
        let p = { (x: CGFloat, y: CGFloat) in unit(CGPoint(x: x, y: flipped ? 1 - y : y), in: rect) }
        path.move(to: p(0.5, 0))
        for (control, end) in [
            ((0, 0.35), (0, 0.7)),
            ((0.01, 1), (0.25, 1)),
            ((0.5, 1), (0.5, 0.7)),
            ((0.5, 1), (0.75, 1)),
            ((1, 1), (1, 0.7)),
            ((1, 0.35), (0.5, 0))
        ] {
            path.addQuadCurve(to: p(end.0, end.1), control: p(control.0, control.1))
        }
    }

    static func defaultInner(_ count: Int) -> CGFloat {
        switch count {
        case ..<4: 1
        case 4: 0
        default: cos(2 * .pi / CGFloat(count)) / cos(.pi / CGFloat(count))
        }
    }

    static func countSlot(_ count: Int, star: Bool, in rect: CGRect, flipped: Bool) -> CGPoint {
        let step = 360 / CGFloat((star ? starRange : polygonRange).upperBound - 2)
        let radians = (90 - CGFloat(count - 3) * step) * .pi / 180
        let r = rect.height / 2 * handleFactor
        return CGPoint(x: r * cos(radians), y: flipped ? -(r * sin(radians)) : r * sin(radians)).applying(circle(rect).from)
    }

    static func count(at point: CGPoint, star: Bool, in rect: CGRect, flipped: Bool, current: Int) -> Int {
        let range = star ? starRange : polygonRange
        var spot = circle(rect).to(point)
        if flipped { spot.y = -spot.y }
        let degrees = atan2(spot.y, spot.x) * 180 / .pi
        var sweep = abs(degrees > 90 ? degrees - 450 : degrees - 90)
        if sweep >= 359 { sweep = 0 }
        let n = min(
            max(3 + Int((sweep / (360 / CGFloat(range.upperBound - 2))).rounded(.toNearestOrAwayFromZero)), range.lowerBound),
            range.upperBound
        )
        if current == range.lowerBound, n != range.lowerBound + 1 { return range.lowerBound }
        if current == range.upperBound, n != range.upperBound - 1 { return range.upperBound }
        return n
    }

    static func innerRadius(at point: CGPoint, toward inner: CGPoint, in rect: CGRect) -> CGFloat {
        let q = CGPoint(x: (point.x - rect.midX) / (rect.width / 2), y: (point.y - rect.midY) / (rect.height / 2))
        let v = CGPoint(x: (inner.x - rect.midX) / (rect.width / 2), y: (inner.y - rect.midY) / (rect.height / 2))
        let length = hypot(v.x, v.y)
        guard length > 0 else { return 0 }
        return min(max((q.x * v.x + q.y * v.y) / length, 0), 1)
    }

    static func speechWidth(at point: CGPoint, model: AKAnnotation) -> CGFloat {
        let rect = model.rectangle
        let circle = circle(rect)
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let tip = model.pointy
        let ray = circle.to(point)
        let r = rect.height / 2
        let length = hypot(ray.x, ray.y)
        guard length > 0 else { return model.pointyWidth }
        let edge = CGPoint(x: ray.x / length * r, y: ray.y / length * r).applying(circle.from)
        let left = (center.x - tip.x) * (edge.y - tip.y) - (center.y - tip.y) * (edge.x - tip.x) > 0
        guard left else { return 0 }
        var width = _width(of: edge, model: model)
        if width > 90, let exit = _exit(from: point, to: tip, in: rect) { width = _width(of: exit, model: model) }
        return min(width, 90)
    }

    static func pushed(_ point: CGPoint, in rect: CGRect, outset: (min: CGFloat, max: CGFloat?)) -> CGPoint? {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        guard point != center else { return nil }
        func reach(_ pad: CGFloat) -> CGFloat {
            let box = rect.insetBy(dx: -pad, dy: -pad)
            return hypot((point.x - center.x) / (box.width / 2), (point.y - center.y) / (box.height / 2))
        }
        let inner = reach(outset.min)
        if inner < 1 { return CGPoint(x: center.x + (point.x - center.x) / inner, y: center.y + (point.y - center.y) / inner) }
        guard let far = outset.max else { return point }
        let outer = reach(far)
        return outer > 1 ? CGPoint(x: center.x + (point.x - center.x) / outer, y: center.y + (point.y - center.y) / outer) : point
    }

    private static func _width(of point: CGPoint, model: AKAnnotation) -> CGFloat {
        let circle = circle(model.rectangle)
        let handle = circle.to(point), tip = circle.to(model.pointy)
        var turn = atan2(tip.y, tip.x) - atan2(handle.y, handle.x)
        turn = turn.truncatingRemainder(dividingBy: 2 * .pi)
        if turn < 0 { turn += 2 * .pi }
        return turn * 2 * 180 / .pi
    }

    private static func _exit(from start: CGPoint, to end: CGPoint, in rect: CGRect) -> CGPoint? {
        let circle = circle(rect)
        let p = circle.to(start), q = circle.to(end)
        let d = CGPoint(x: q.x - p.x, y: q.y - p.y)
        let r = rect.height / 2
        let a = d.x * d.x + d.y * d.y
        let b = 2 * (p.x * d.x + p.y * d.y)
        let c = p.x * p.x + p.y * p.y - r * r
        let disc = b * b - 4 * a * c
        guard a > 0, disc >= 0 else { return nil }
        let t = [(-b + disc.squareRoot()) / (2 * a), (-b - disc.squareRoot()) / (2 * a)].first { (0 ... 1).contains($0) }
        return t.map { CGPoint(x: start.x + (end.x - start.x) * $0, y: start.y + (end.y - start.y) * $0) }
    }
}

struct AKArrowCurve {
    let start: CGPoint
    let end: CGPoint
    let mid: CGPoint
    let width: CGFloat
    let style: Int
    let brush: Bool

    var straight: Bool {
        mid == CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
    }

    var controls: (CGPoint, CGPoint) {
        let d = CGPoint(x: end.x - start.x, y: end.y - start.y)
        let length = hypot(d.x, d.y)
        let u = length > 0 ? CGPoint(x: d.x / length, y: d.y / length) : .zero
        let c = CGPoint(x: (end.x + start.x) * 0.5, y: (end.y + start.y) * 0.5)
        let m = CGPoint(x: mid.x - c.x, y: mid.y - c.y)
        let reach = hypot(m.x, m.y)
        let k = reach / 0.75
        let dir = reach == 0 ? CGPoint(x: 1, y: 0) : CGPoint(x: m.x / reach, y: m.y / reach)
        let p = CGPoint(x: c.x.addingProduct(k, dir.x), y: c.y.addingProduct(k, dir.y))
        let sixth = length * 0.16666666666666666
        return (
            CGPoint(x: p.x - sixth * u.x, y: p.y - sixth * u.y),
            CGPoint(x: p.x.addingProduct(sixth, u.x), y: p.y.addingProduct(sixth, u.y))
        )
    }

    func point(at t: CGFloat) -> CGPoint {
        let (c1, c2) = controls
        func axis(_ p0: CGFloat, _ p1: CGFloat, _ p2: CGFloat, _ p3: CGFloat) -> CGFloat {
            let u = 1 - t, u2 = u * u, u3 = u * u2, t2 = t * t, t3 = t * t2
            return (t * (u2 * (p1 * 3))).addingProduct(p0, u3).addingProduct(u * (p2 * 3), t2).addingProduct(p3, t3)
        }
        return CGPoint(x: axis(start.x, c1.x, c2.x, end.x), y: axis(start.y, c1.y, c2.y, end.y))
    }

    var drawable: (start: Bool, end: Bool) {
        let reach = width * 5
        if style & 3 == 3 {
            return (start.distance(to: mid) > reach, end.distance(to: mid) > reach)
        }
        let long = start.distance(to: end) > reach
        return (style & 1 != 0 && long, style & 2 != 0 && long)
    }

    struct Heads {
        let start: CGPath?
        let end: CGPath?
        let from: CGFloat
        let to: CGFloat
    }

    var heads: Heads {
        guard start != end else { return Heads(start: nil, end: nil, from: 0, to: 1) }
        let length = brush ? width * 5 * 0.7 : width * 5
        let shown = drawable
        var from: CGFloat = 0, to: CGFloat = 1
        var tips: (start: CGPoint?, end: CGPoint?) = (nil, nil)
        if shown.end {
            var t: CGFloat = 1
            repeat {
                t += -0.025
                if let hit = _cut(point(at: t), end, length) {
                    tips.end = hit
                    to = t + 0.025
                    break
                }
            } while t > 0
        }
        if shown.start {
            var t: CGFloat = 0
            repeat {
                t += 0.025
                if let hit = _cut(point(at: t), start, length) {
                    tips.start = hit
                    from = t + -0.025
                    break
                }
            } while t < 1
        }
        return Heads(start: tips.start.flatMap { _head($0, start) }, end: tips.end.flatMap { _head($0, end) }, from: from, to: to)
    }

    func shaft(from: CGFloat, to: CGFloat, headed: Bool) -> CGPath {
        let path = CGMutablePath()
        guard start != end else {
            path.move(to: start)
            path.addLine(to: start)
            return path
        }
        let shown = drawable
        guard headed, shown.start || shown.end else {
            let (c1, c2) = controls
            path.move(to: start)
            path.addCurve(to: end, control1: c1, control2: c2)
            return path
        }
        path.move(to: point(at: from))
        let last = to + 0.025
        var t = from
        while t <= last {
            if t >= 1 {
                path.addLine(to: point(at: 0.99))
                break
            }
            path.addLine(to: point(at: t))
            t += 0.025
        }
        return path
    }

    func drawingBounds(label: CGRect?) -> CGRect {
        let heads = heads
        let path = CGMutablePath()
        for head in [heads.start, heads.end].compactMap(\.self) {
            path.addPath(head)
        }
        path.addPath(shaft(from: heads.from, to: heads.to, headed: true).copy(
            strokingWithWidth: max(width, 1),
            lineCap: .square,
            lineJoin: .miter,
            miterLimit: 10
        ))
        var box = path.boundingBox.insetBy(dx: -width, dy: -width)
        if let label { box = box.union(label.insetBy(dx: -5, dy: -1)) }
        return box.insetBy(dx: -1, dy: -1)
    }

    var endingBounds: CGRect {
        [(style & 1 != 0, start, end), (style & 2 != 0, end, start)].reduce(CGRect.null) { box, item in
            let (shown, tip, other) = item
            let d = CGPoint(x: tip.x - other.x, y: tip.y - other.y)
            let length = hypot(d.x, d.y)
            guard shown, length > 0, width > 0 else { return box }
            let u = CGPoint(x: d.x / length, y: d.y / length), n = CGPoint(x: -u.y, y: u.x)
            let back = CGPoint(x: tip.x - 3 * width * u.x, y: tip.y - 3 * width * u.y)
            let head = CGMutablePath()
            head.addLines(between: [
                tip,
                CGPoint(x: back.x + 1.5 * width * n.x, y: back.y + 1.5 * width * n.y),
                CGPoint(x: back.x - 1.5 * width * n.x, y: back.y - 1.5 * width * n.y)
            ])
            head.closeSubpath()
            let stroked = head.copy(strokingWithWidth: width, lineCap: .butt, lineJoin: .miter, miterLimit: 10)
            return box.union(stroked.boundingBoxOfPath.insetBy(dx: -1, dy: -1))
        }
    }

    func moved(start next: CGPoint, end other: CGPoint) -> CGPoint {
        let old = CGPoint(x: end.x - start.x, y: end.y - start.y), new = CGPoint(x: other.x - next.x, y: other.y - next.y)
        let length = hypot(old.x, old.y)
        guard length > 0 else { return CGPoint(x: (next.x + other.x) / 2, y: (next.y + other.y) / 2) }
        let k = hypot(new.x, new.y) / length
        let map = CGAffineTransform(translationX: -start.x, y: -start.y)
            .concatenating(CGAffineTransform(rotationAngle: -atan2(old.y, old.x)))
            .concatenating(CGAffineTransform(scaleX: k, y: k))
            .concatenating(CGAffineTransform(rotationAngle: atan2(new.y, new.x)))
            .concatenating(CGAffineTransform(translationX: next.x, y: next.y))
        return mid.applying(map)
    }

    private func _cut(_ from: CGPoint, _ tip: CGPoint, _ radius: CGFloat) -> CGPoint? {
        let d = CGPoint(x: from.x - tip.x, y: from.y - tip.y)
        let length = hypot(d.x, d.y)
        guard length >= radius, length > 0 else { return nil }
        return CGPoint(x: tip.x + d.x * radius / length, y: tip.y + d.y * radius / length)
    }

    private func _head(_ base: CGPoint, _ tip: CGPoint) -> CGPath? {
        let d = CGPoint(x: tip.x - base.x, y: tip.y - base.y)
        let length = hypot(d.x, d.y)
        guard abs(length) >= 0.0005 else { return nil }
        let a = width * d.y * 2.5 / length, b = width * d.x * 2.5 / length
        let path = CGMutablePath()
        path.addLines(between: [CGPoint(x: base.x - a, y: base.y + b), tip, CGPoint(x: base.x + a, y: base.y - b)])
        path.closeSubpath()
        return path
    }
}
