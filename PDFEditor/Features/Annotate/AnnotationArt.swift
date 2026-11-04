import AppKit

@MainActor
enum AnnotationArt {
    static func drawer(for annot: Annot) -> ((CGContext) -> Void)? {
        let mode = annot.blend
        return _drawer(for: annot).map { draw in { context in context.blending(mode) { draw(context) } } }
    }

    private static func _drawer(for annot: Annot) -> ((CGContext) -> Void)? {
        if MeasureArt.isMeasurement(annot) { return MeasureArt.drawer(for: annot) }
        switch annot.subtype {
        case "Widget": return FieldAppearance.drawer(for: annot)
        case "Highlight", "Underline", "StrikeOut", "Squiggly": return _markup(annot)
        case "FreeText": return _freeText(annot)
        case "Square", "Circle", "Polygon", "PolyLine": return _shape(annot)
        case "Line": return _line(annot)
        case "Ink": return _ink(annot)
        case "Text": return _note(annot)
        case "Stamp": return _stamp(annot)
        default: return nil
        }
    }

    static func multiplies(_ annot: Annot) -> Bool {
        annot.blend == .multiply
    }

    static func refresh(_ annot: Annot) {
        if let draw = drawer(for: annot), let form = Appearance.form(annot.rect, in: annot.store, draw: draw) {
            annot.setAppearance(form)
        }
    }

    static func stamp(_ art: Art, rect: CGRect, icon: String?, in doc: Doc, author: String?) -> Annot? {
        guard let form = Appearance.form(rect, in: doc.store, draw: { art.draw(in: rect, context: $0) }) else { return nil }
        let annot = Annot.make("Stamp", rect: rect, in: doc, author: author)
        annot.icon = icon
        annot.setAppearance(form)
        return annot
    }

    private static func _markup(_ annot: Annot) -> (CGContext) -> Void {
        let color = annot.stroke?.cg
        let quads = annot.quads
        let kind = annot.subtype
        return { context in
            guard let color else { return }
            context.setFillColor(color)
            context.setStrokeColor(color)
            if kind == "Highlight" {
                for quad in quads {
                    context.addLines(between: quad.points)
                    context.closePath()
                }
                context.fillPath()
                return
            }
            for quad in quads {
                let (frame, size) = _local(quad)
                let width = max(size.height / 16, 0.5)
                context.saveGState()
                context.concatenate(frame)
                context.setLineWidth(width)
                switch kind {
                case "Underline":
                    context.addLines(between: [CGPoint(x: 0, y: width), CGPoint(x: size.width, y: width)])
                case "StrikeOut":
                    context.addLines(between: [CGPoint(x: 0, y: size.height / 2), CGPoint(x: size.width, y: size.height / 2)])
                default:
                    let amplitude = max(size.height * 0.06, 0.6)
                    context.addLines(between: stride(from: 0, through: size.width, by: amplitude * 2).enumerated().map { index, x in
                        CGPoint(x: x, y: amplitude * (index.isMultiple(of: 2) ? 0.5 : 2.5))
                    })
                }
                context.strokePath()
                context.restoreGState()
            }
        }
    }

    private static func _local(_ quad: Quad) -> (CGAffineTransform, CGSize) {
        let p = quad.points
        let angle = atan2(p[1].y - p[0].y, p[1].x - p[0].x)
        let frame = CGAffineTransform(translationX: p[0].x, y: p[0].y).rotated(by: angle)
        return (frame, CGSize(width: p[0].distance(to: p[1]), height: p[0].distance(to: p[3])))
    }

    private static func _freeText(_ annot: Annot) -> (CGContext) -> Void {
        let rect = annot.inner
        let turn = annot.rotation
        let fill = annot.fill?.cg
        let stroke = annot.stroke?.cg
        let width = annot.hasBorder ? annot.borderWidth : 0
        let dash = annot.dash
        let text = annot.attributedText
        let callout = annot.intent == "FreeTextCallout" ? annot.callout : []
        let ending = annot.value("LE").name ?? "None"
        let reach = annot.borderWidth
        return { context in
            if let stroke, reach > 0, callout.count > 1 {
                context.saveGState()
                context.setStrokeColor(stroke)
                context.setLineWidth(reach)
                context.setLineJoin(.round)
                context.addLines(between: callout)
                context.strokePath()
                _ending(ending, along: (callout[1], callout[0]), width: reach, fill: fill, in: context)
                context.restoreGState()
            }
            let box = _upright(context, rect, turn)
            if let fill {
                context.setFillColor(fill)
                context.fill(box)
            }
            if let stroke, width > 0 {
                context.setStrokeColor(stroke)
                context.setLineWidth(width)
                context.setLineDash(phase: 0, lengths: dash)
                context.stroke(box.insetBy(dx: width / 2, dy: width / 2))
            }
            FreeTextLayout.draw(text, in: box.insetBy(dx: FreeTextLayout.inset, dy: FreeTextLayout.inset), context: context)
        }
    }

    static func outline(_ annot: Annot) -> CGPath {
        let width = annot.borderWidth
        let closed = annot.subtype != "PolyLine"
        let cloud = closed ? annot.cloud : nil
        if annot.subtype == "Square" || annot.subtype == "Circle" {
            let rect = annot.rect.insetBy(dx: annot.margin, dy: annot.margin)
            return Cloud.outline(rect, ellipse: annot.subtype == "Circle", width: width, intensity: cloud)
        }
        return annot.outline(closed: closed) ?? Cloud.polygon(annot.vertices, closed: closed, width: width, intensity: cloud)
    }

    private static func _shape(_ annot: Annot) -> (CGContext) -> Void {
        let width = annot.borderWidth
        let closed = annot.subtype != "PolyLine"
        let path = outline(annot)
        let stroke = width > 0 ? annot.stroke?.ns : nil
        let fill = annot.fill
        let hatch = closed ? annot.hatch : nil
        let dash = annot.dash
        let points = annot.points
        let endings = closed || points.count < 2 ? nil : annot.endings
        return { context in
            context.setLineWidth(width)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.setLineDash(phase: 0, lengths: dash)
            context.paint(path, fill: closed ? fill?.ns : nil, hatch: hatch, stroke: stroke)
            guard let endings, let stroke else { return }
            context.setLineDash(phase: 0, lengths: [])
            context.setStrokeColor(stroke.cgColor)
            _ending(endings.start, along: (points[1], points[0]), width: width, fill: fill?.cg, in: context)
            _ending(endings.end, along: (points[points.count - 2], points[points.count - 1]), width: width, fill: fill?.cg, in: context)
        }
    }

    private static func _line(_ annot: Annot) -> ((CGContext) -> Void)? {
        guard let (start, end) = annot.line else { return nil }
        let width = annot.borderWidth
        let stroke = annot.stroke
        let fill = annot.fill?.cg
        let dash = annot.dash
        let endings = annot.endings
        let leaders = Leaders(annot)
        let caption = annot.value("Cap") == .bool(true) ? stroke.flatMap { MeasureCaption(annot.contents, color: $0.ns) } : nil
        let top = annot.value("CP").name == "Top"
        let shift = annot.value("CO").numbers ?? []
        let rotation = annot.page?.rotation ?? 0
        return { context in
            guard let stroke, width > 0 else { return }
            let length = start.distance(to: end)
            let angle = atan2(end.y - start.y, end.x - start.x)
            let level = leaders.level
            context.saveGState()
            defer { context.restoreGState() }
            context.translateBy(x: start.x, y: start.y)
            context.rotate(by: angle)
            context.setStrokeColor(stroke.cg)
            context.setLineWidth(width)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            leaders.add(to: context, length: length)
            context.strokePath()
            let flip = MeasureCaption.flip(angle, rotation: rotation)
            let sign: CGFloat = flip == 0 ? 1 : -1
            let lift = top ? (caption?.height ?? 0) / 2 + width : 0
            let center = CGPoint(x: length / 2 + sign * (shift.first ?? 0), y: level + sign * (lift + (shift.dropFirst().first ?? 0)))
            let gap = top ? 0 : caption.map { $0.width / 2 + width } ?? 0
            let spans: [(CGFloat, CGFloat)] = gap > 0 ? [(0, center.x - gap), (center.x + gap, length)] : [(0, length)]
            context.setLineDash(phase: 0, lengths: dash)
            for (a, b) in spans where b > a {
                context.move(to: CGPoint(x: a, y: level))
                context.addLine(to: CGPoint(x: b, y: level))
            }
            context.strokePath()
            context.setLineDash(phase: 0, lengths: [])
            let (head, tail) = (CGPoint(x: 0, y: level), CGPoint(x: length, y: level))
            _ending(endings.end, along: (head, tail), width: width, fill: fill, in: context)
            _ending(endings.start, along: (tail, head), width: width, fill: fill, in: context)
            caption?.draw(at: center, angle: flip, pill: false, in: context)
        }
    }

    private static func _ending(
        _ style: String,
        along segment: (tail: CGPoint, tip: CGPoint),
        width: CGFloat,
        fill: CGColor?,
        in context: CGContext
    ) {
        let size = max(width * 3, 6)
        let spread = CGFloat.pi / 6
        let back = CGPoint(x: -size * cos(spread), y: size * sin(spread))
        context.saveGState()
        defer { context.restoreGState() }
        let (tail, tip) = segment
        context.translateBy(x: tip.x, y: tip.y)
        context.rotate(by: atan2(tip.y - tail.y, tip.x - tail.x))
        let half = size / 2
        var closed = true
        switch style {
        case "OpenArrow", "ROpenArrow", "ClosedArrow", "RClosedArrow":
            let flip: CGFloat = style.hasPrefix("R") ? -1 : 1
            context.addLines(between: [CGPoint(x: back.x * flip, y: back.y), .zero, CGPoint(x: back.x * flip, y: -back.y)])
            closed = style.hasSuffix("ClosedArrow")
            if closed { context.closePath() }
        case "Square":
            context.addRect(CGRect(x: -half, y: -half, width: size, height: size))
        case "Circle":
            context.addEllipse(in: CGRect(x: -half, y: -half, width: size, height: size))
        case "Diamond":
            context.addLines(between: [CGPoint(x: half, y: 0), CGPoint(x: 0, y: half), CGPoint(x: -half, y: 0), CGPoint(x: 0, y: -half)])
            context.closePath()
        case "Butt":
            context.addLines(between: [CGPoint(x: 0, y: -half), CGPoint(x: 0, y: half)])
            closed = false
        case "Slash":
            let tilt = CGPoint(x: half * sin(spread), y: half * cos(spread))
            context.addLines(between: [CGPoint(x: -tilt.x, y: -tilt.y), tilt])
            closed = false
        default:
            return
        }
        if closed, let fill {
            context.setFillColor(fill)
            context.drawPath(using: .fillStroke)
        } else {
            context.strokePath()
        }
    }

    private static func _ink(_ annot: Annot) -> (CGContext) -> Void {
        let strokes = annot.strokes
        let outline = annot.outline(closed: false)
        let width = annot.borderWidth
        let color = annot.stroke?.ns
        return { context in
            guard let color else { return }
            guard let outline else { return InkSignature.stroke(strokes, color: color, in: context) }
            context.setStrokeColor(color.cgColor)
            context.setLineWidth(width)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.addPath(outline)
            context.strokePath()
        }
    }

    private static func _note(_ annot: Annot) -> (CGContext) -> Void {
        let rect = annot.rect
        let comment = annot.icon == "Comment"
        let color = (annot.stroke ?? ToolKind.note.defaults.color).cg
        return { context in
            let side = min(rect.width, rect.height)
            let box = CGRect(x: rect.midX - side / 2, y: rect.midY - side / 2, width: side, height: side)
                .insetBy(dx: side * 0.08, dy: side * 0.08)
            let (outline, lines) = comment ? _bubble(box) : _sheet(box)
            context.setLineWidth(max(side / 24, 0.5))
            context.setLineJoin(.round)
            context.setFillColor(color)
            context.setStrokeColor(CGColor(gray: 0, alpha: 0.6))
            context.addPath(outline)
            context.drawPath(using: .fillStroke)
            context.addPath(lines)
            context.strokePath()
        }
    }

    private static func _bubble(_ box: CGRect) -> (CGPath, CGPath) {
        let body = CGRect(x: box.minX, y: box.minY + box.height * 0.25, width: box.width, height: box.height * 0.75)
        let radius = box.width * 0.15
        let outline = CGMutablePath()
        outline.move(to: CGPoint(x: body.midX, y: body.minY))
        outline.addArc(tangent1End: CGPoint(x: body.maxX, y: body.minY), tangent2End: CGPoint(x: body.maxX, y: body.maxY), radius: radius)
        outline.addArc(tangent1End: CGPoint(x: body.maxX, y: body.maxY), tangent2End: CGPoint(x: body.minX, y: body.maxY), radius: radius)
        outline.addArc(tangent1End: CGPoint(x: body.minX, y: body.maxY), tangent2End: CGPoint(x: body.minX, y: body.minY), radius: radius)
        outline.addArc(tangent1End: CGPoint(x: body.minX, y: body.minY), tangent2End: CGPoint(x: body.maxX, y: body.minY), radius: radius)
        outline.addLine(to: CGPoint(x: body.minX + body.width * 0.25, y: body.minY))
        outline.addLine(to: CGPoint(x: box.minX + box.width * 0.15, y: box.minY))
        outline.closeSubpath()
        return (outline, _rules(body.insetBy(dx: body.width * 0.2, dy: body.height * 0.25), count: 3))
    }

    private static func _sheet(_ box: CGRect) -> (CGPath, CGPath) {
        let fold = box.width * 0.3
        let corner = CGPoint(x: box.maxX - fold, y: box.maxY - fold)
        let outline = CGMutablePath()
        outline.addLines(between: [
            CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.minY), CGPoint(x: box.maxX, y: corner.y),
            CGPoint(x: corner.x, y: box.maxY), CGPoint(x: box.minX, y: box.maxY)
        ])
        outline.closeSubpath()
        let lines = CGMutablePath()
        lines.addLines(between: [CGPoint(x: corner.x, y: box.maxY), corner, CGPoint(x: box.maxX, y: corner.y)])
        let body = CGRect(x: box.minX, y: box.minY, width: box.width, height: box.height - fold)
        lines.addPath(_rules(body.insetBy(dx: box.width * 0.2, dy: box.height * 0.15), count: 3))
        return (outline, lines)
    }

    private static func _rules(_ rect: CGRect, count: Int) -> CGPath {
        let path = CGMutablePath()
        for index in 0 ..< count {
            let y = rect.minY + rect.height * CGFloat(index) / CGFloat(max(count - 1, 1))
            path.addLines(between: [CGPoint(x: rect.minX, y: y), CGPoint(x: rect.maxX, y: y)])
        }
        return path
    }

    private static func _stamp(_ annot: Annot) -> ((CGContext) -> Void)? {
        guard let style = StampStyle(annot) else { return nil }
        let rect = annot.rect
        let turn = annot.rotation
        let date = annot.created ?? annot.modified ?? Date()
        return { context in style.draw(in: _upright(context, rect, turn), context: context, date: date) }
    }

    private static func _upright(_ context: CGContext, _ rect: CGRect, _ turn: Int) -> CGRect {
        guard turn != 0 else { return rect }
        context.translateBy(x: rect.midX, y: rect.midY)
        context.rotate(by: CGFloat(turn) * .pi / 180)
        context.translateBy(x: -rect.midX, y: -rect.midY)
        return rect.turned(turn)
    }
}

struct Leaders {
    let ll: CGFloat
    let lle: CGFloat
    let llo: CGFloat

    init(ll: CGFloat, lle: CGFloat, llo: CGFloat = 0) {
        self.ll = ll
        self.lle = lle
        self.llo = llo
    }

    init(_ annot: Annot) {
        // positive LL goes left of start to end
        let ll = CGFloat(annot.value("LL").number ?? 0)
        self.init(ll: ll, lle: CGFloat(annot.value("LLE").number ?? 0), llo: ll == 0 ? 0 : CGFloat(annot.value("LLO").number ?? 0))
    }

    var side: CGFloat {
        ll < 0 ? -1 : 1
    }

    var base: CGFloat {
        side * llo
    }

    var level: CGFloat {
        ll + base
    }

    var reach: CGFloat {
        level + side * lle
    }

    func add(to context: CGContext, length: CGFloat) {
        guard ll != 0 || lle != 0 else { return }
        for x in [0, length] {
            context.move(to: CGPoint(x: x, y: base))
            context.addLine(to: CGPoint(x: x, y: reach))
        }
    }
}

extension Annot {
    var hasBorder: Bool {
        dict["BS"] != nil || dict["Border"] != nil
    }
}

extension CGRect {
    func turned(_ degrees: Int) -> CGRect {
        degrees % 180 == 0 ? self : CGRect(x: midX - height / 2, y: midY - width / 2, width: height, height: width)
    }
}
