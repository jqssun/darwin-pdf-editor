#if os(macOS)
import AppKit
#else
import UIKit
#endif

@MainActor
enum AnnotationArt {
    static func drawer(for annot: Annot, text: Bool = true) -> ((CGContext) -> Void)? {
        let mode = annot.blend
        let tilt = annot.akTilt
        let center = CGPoint(x: annot.akFrame.midX, y: annot.akFrame.midY)
        let words = text ? AKShapeText.layout(of: annot) : nil
        return _drawer(for: annot).map { draw in { context in context.blending(mode) {
            if tilt != 0 {
                context.translateBy(x: center.x, y: center.y)
                context.rotate(by: tilt)
                context.translateBy(x: -center.x, y: -center.y)
            }
            draw(context)
            words?.draw(in: context)
        } } }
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
        case "FileAttachment": return _attachment(annot)
        case "Caret": return _caret(annot)
        case "Stamp": return _ak(annot) ?? _stamp(annot) ?? _picture(annot)
        case "Redact": return _redact(annot)
        default: return nil
        }
    }

    static func multiplies(_ annot: Annot) -> Bool {
        annot.blend == .multiply
    }

    static func refresh(_ annot: Annot) {
        if AKCompat.isOn { AKExtras.sync(annot) }
        paint(annot)
    }

    static func paint(_ annot: Annot) {
        guard let draw = drawer(for: annot) else { return }
        let rect = annot.rect
        let form = annot.akRotatable == nil ? Appearance.form(rect, in: annot.store, draw: draw) : Appearance.form(
            CGRect(origin: .zero, size: rect.size),
            in: annot.store
        ) { context in
            context.translateBy(x: -rect.minX, y: -rect.minY)
            context.clip(to: rect)
            draw(context)
        }
        if let form { annot.setAppearance(form) }
    }

    static func stamp(_ art: Art, rect: CGRect, icon: String? = nil, in doc: Doc, author: String?) -> Annot? {
        guard let form = Appearance.form(rect, in: doc.store, draw: { art.draw(in: rect, context: $0) }) else { return nil }
        let annot = Annot.make("Stamp", rect: rect, in: doc, author: author)
        if art is ImageSignature {
            annot.intent = ImageStamp.intent
        } else {
            annot.icon = icon
        }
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

    private static func _redact(_ annot: Annot) -> (CGContext) -> Void {
        let color = (annot.stroke ?? .red).cg
        let quads = annot.quads
        let areas = quads.isEmpty ? [annot.rect.insetBy(dx: 0.5, dy: 0.5).corners] : quads.map(\.points)
        return { context in
            context.setStrokeColor(color)
            context.setLineWidth(1)
            for area in areas {
                context.addLines(between: area)
                context.closePath()
            }
            context.strokePath()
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
            let rect = annot.akFrame.insetBy(dx: annot.margin, dy: annot.margin)
            let box = rect.insetBy(dx: width / 2, dy: width / 2)
            if annot.subtype == "Square", cloud == nil, let corner = annot.akModel?.cornerRadius, corner > 0, box.width > 0,
               box.height > 0
            {
                let radius = min(corner, box.width / 2, box.height / 2)
                return CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil)
            }
            return Cloud.outline(rect, ellipse: annot.subtype == "Circle", width: width, intensity: cloud)
        }
        return annot.outline(closed: closed) ?? Cloud.polygon(annot.vertices, closed: closed, width: width, intensity: cloud)
    }

    private static func _shape(_ annot: Annot) -> (CGContext) -> Void {
        let width = annot.borderWidth
        let closed = annot.subtype != "PolyLine"
        let path = outline(annot)
        let stroke = width > 0 ? annot.stroke?.platform : nil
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
            context.paint(path, fill: closed ? fill?.platform : nil, hatch: hatch, stroke: stroke)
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
        if let curve = annot.akCurve {
            let dash = annot.dash.isEmpty ? [] : [width + 7, width * 3 + 4]
            return { context in
                guard let stroke, width > 0 else { return }
                let heads = curve.heads
                context.setFillColor(stroke.cg)
                for path in [heads.start, heads.end].compactMap(\.self) {
                    context.addPath(path)
                    context.fillPath()
                }
                _standard(width, dash: dash, in: context)
                context.setStrokeColor(stroke.cg)
                context.addPath(curve.shaft(from: heads.from, to: heads.to, headed: true))
                context.strokePath()
            }
        }
        let fill = annot.fill?.cg
        let dash = annot.dash
        let endings = annot.endings
        let layout = _LineLayout(annot, start: start, end: end)
        return { context in
            guard let stroke, width > 0 else { return }
            let (length, level, center) = (layout.length, layout.leaders.level, layout.center)
            context.saveGState()
            defer { context.restoreGState() }
            context.concatenate(layout.place)
            context.setStrokeColor(stroke.cg)
            context.setLineWidth(width)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            layout.leaders.add(to: context, length: length)
            context.strokePath()
            let gap = layout.top ? 0 : layout.caption.map { $0.width / 2 + width } ?? 0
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
            layout.caption?.draw(at: center, angle: layout.flip, pill: false, in: context)
        }
    }

    private static func _endingSize(_ width: CGFloat) -> CGFloat {
        max(width * 3, 6)
    }

    static func lineFrame(_ annot: Annot) -> CGRect? {
        guard annot.akCurve == nil, let (start, end) = annot.line else { return nil }
        let layout = _LineLayout(annot, start: start, end: end)
        let leaders = layout.leaders
        let pad = _endingSize(annot.borderWidth) + annot.borderWidth
        let ys = [0, leaders.base, leaders.level, leaders.reach]
        var local = CGRect(x: 0, y: ys.min() ?? 0, width: layout.length, height: (ys.max() ?? 0) - (ys.min() ?? 0)).insetBy(dx: -pad, dy: -pad)
        if let caption = layout.caption { local = local.union(caption.frame(at: layout.center, angle: layout.flip, pill: false)) }
        return local.applying(layout.place)
    }

    private static func _ending(
        _ style: String,
        along segment: (tail: CGPoint, tip: CGPoint),
        width: CGFloat,
        fill: CGColor?,
        in context: CGContext
    ) {
        let size = _endingSize(width)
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
        let color = annot.stroke?.platform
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
        NoteIcon.drawer(annot.icon, in: annot.rect, color: _tint(annot).platform)
    }

    private static func _attachment(_ annot: Annot) -> (CGContext) -> Void {
        AttachmentIcon.drawer(annot.icon, in: annot.rect, color: _tint(annot))
    }

    private static func _tint(_ annot: Annot) -> RGBA {
        annot.stroke ?? ToolKind.note.defaults.color
    }

    private static func _caret(_ annot: Annot) -> (CGContext) -> Void {
        let color = (annot.stroke ?? .red).cg
        var box = annot.inner
        let path = CGMutablePath()
        if annot.value("Sy").name == "P" {
            let rect = annot.rect
            let (left, right) = (box.minX - rect.minX, rect.maxX - box.maxX)
            let mark: CGRect
            if max(left, right) > 0 {
                let row = CGRect(x: rect.minX, y: box.minY, width: rect.width, height: box.height)
                mark = row.divided(atDistance: max(left, right), from: right >= left ? .maxXEdge : .minXEdge).slice
            } else {
                (mark, box) = box.divided(atDistance: box.width / 2, from: .maxXEdge)
            }
            path.addPath(_pilcrow, transform: CGAffineTransform(fitting: _pilcrow.boundingBoxOfPath, into: mark))
        }
        let thick = min(box.width, box.height) * 0.15
        let arm = hypot(box.width / 2, box.height)
        let (dx, dy) = (thick * arm / box.height, thick * arm / (box.width / 2))
        path.addLines(between: [
            CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.midX, y: box.maxY), CGPoint(x: box.maxX, y: box.minY),
            CGPoint(x: box.maxX - dx, y: box.minY), CGPoint(x: box.midX, y: box.maxY - dy), CGPoint(x: box.minX + dx, y: box.minY)
        ])
        path.closeSubpath()
        return { context in
            context.setFillColor(color)
            context.addPath(path)
            context.fillPath()
        }
    }

    private static let _pilcrow: CGPath = {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 3.9, y: 10))
        path.addArc(center: CGPoint(x: 2.75, y: 7.25), radius: 2.75, startAngle: .pi / 2, endAngle: .pi * 3 / 2, clockwise: false)
        path.addLine(to: CGPoint(x: 3.9, y: 4.5))
        path.closeSubpath()
        path.addRects([CGRect(x: 3, y: 0, width: 0.9, height: 10), CGRect(x: 4.8, y: 0, width: 0.9, height: 10), CGRect(x: 3, y: 9.1, width: 2.7, height: 0.9)])
        return path
    }()

    private static func _picture(_ annot: Annot) -> ((CGContext) -> Void)? {
        guard annot.akTilt != 0, case let .data(png)? = annot.akRotatable?["imageAsData"],
              let source = CGImageSourceCreateWithData(png as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }
        let rect = annot.akFrame
        return { context in context.draw(image, in: rect) }
    }

    private static func _ak(_ annot: Annot) -> ((CGContext) -> Void)? {
        guard annot.akKind?.isShape == true, let model = annot.akModel, let path = model.outline else { return nil }
        let width = annot.borderWidth
        let stroke = width > 0 ? annot.stroke?.cg : nil
        let fill = annot.fill?.cg
        let dash = model.flag("dashed") ? [width + 7, width * 3 + 4] : []
        return { context in
            if let fill {
                context.setFillColor(fill)
                context.addPath(path)
                context.fillPath()
            }
            guard let stroke else { return }
            _standard(width, dash: dash, in: context)
            context.setStrokeColor(stroke)
            context.addPath(path)
            context.strokePath()
        }
    }

    private static func _standard(_ width: CGFloat, dash: [CGFloat], in context: CGContext) {
        context.setLineWidth(width)
        context.setLineCap(.square)
        context.setLineJoin(.miter)
        context.setMiterLimit(10)
        context.setLineDash(phase: 1, lengths: dash)
    }

    private static func _stamp(_ annot: Annot) -> ((CGContext) -> Void)? {
        guard let style = StampStyle(annot) else { return nil }
        let rect = annot.akFrame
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

private struct _LineLayout {
    let leaders: Leaders
    let caption: MeasureCaption?
    let top: Bool
    let length: CGFloat
    let flip: CGFloat
    let center: CGPoint
    let place: CGAffineTransform

    init(_ annot: Annot, start: CGPoint, end: CGPoint) {
        leaders = Leaders(annot)
        caption = annot.value("Cap") == .bool(true) ? annot.stroke.flatMap { MeasureCaption(annot.contents, color: $0.platform) } : nil
        top = annot.value("CP").name == "Top"
        length = start.distance(to: end)
        let angle = atan2(end.y - start.y, end.x - start.x)
        flip = MeasureCaption.flip(angle, rotation: annot.page?.rotation ?? 0)
        let shift = annot.value("CO").numbers ?? []
        let sign: CGFloat = flip == 0 ? 1 : -1
        let lift = top ? (caption?.height ?? 0) / 2 + annot.borderWidth : 0
        center = CGPoint(x: length / 2 + sign * (shift.first ?? 0), y: leaders.level + sign * (lift + (shift.dropFirst().first ?? 0)))
        place = CGAffineTransform(translationX: start.x, y: start.y).rotated(by: angle)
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
