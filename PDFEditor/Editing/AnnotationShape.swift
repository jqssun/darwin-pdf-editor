import CoreGraphics

struct AnnotationShape {
    let bounds: CGRect
    let tilt: CGFloat
    let model: AKAnnotation?
    let inner: CGRect
    let ink: [[CGPoint]]
    let quads: [Quad]
    let line: (start: CGPoint, end: CGPoint)?
    let vertices: [CGPoint]
    let path: [[CGPoint]]
    let callout: [CGPoint]
    let popup: CGRect?
    let signatures: [(stamp: Annot, shape: AnnotationShape)]

    @MainActor
    init(_ annot: Annot) {
        model = annot.akRotatable
        bounds = annot.akFrame
        tilt = annot.akTilt
        inner = annot.inner
        ink = annot.ink
        quads = annot.quads
        line = annot.line
        vertices = annot.vertices
        path = annot.path
        callout = annot.callout
        popup = annot.popup?.rect
        let field = annot.isWidget && annot.field.kind == .signature
        signatures = field ? SignaturePlacement.signatures(in: annot).map { ($0, AnnotationShape($0)) } : []
    }

    @MainActor
    func apply(to annot: Annot, bounds next: CGRect, flip: (x: Bool, y: Bool) = (false, false)) {
        let map = CGAffineTransform(translationX: -bounds.minX, y: -bounds.minY)
            .concatenating(CGAffineTransform(
                scaleX: bounds.width > 0 ? next.width / bounds.width : 1,
                y: bounds.height > 0 ? next.height / bounds.height : 1
            ))
            .concatenating(CGAffineTransform(translationX: next.minX, y: next.minY))
        if model == nil { annot.rect = next }
        if !vertices.isEmpty {
            annot.vertices = _vertices(in: next)
        }
        if !ink.isEmpty {
            annot.ink = ink.map { $0.map { $0.applying(map) } }
        }
        if !path.isEmpty {
            annot.path = path.map { $0.map { $0.applying(map) } }
        }
        if !callout.isEmpty {
            annot.callout = callout.map { $0.applying(map) }
        }
        if !quads.isEmpty {
            annot.quads = quads.map { Quad($0.points.map { $0.applying(map) }) }
        }
        if let line {
            annot.line = (line.start.applying(map), line.end.applying(map))
        }
        if let popup, let window = annot.popup {
            window.rect = popup.offsetBy(dx: next.minX - bounds.minX, dy: next.maxY - bounds.maxY)
        }
        for (stamp, shape) in signatures {
            let moved = shape.bounds.offsetBy(dx: next.minX - bounds.minX, dy: next.minY - bounds.minY)
            shape.apply(to: stamp, bounds: next.size == bounds.size ? moved : shape.bounds.size.fitted(in: annot.slot))
        }
        if MeasureArt.isMeasurement(annot) {
            MeasureArt.remeasure(annot)
        }
        if var model, let kind = model.kind {
            let pad = kind.border(width: model.strokeWidth) + annot.akEdge
            let old = model.rectangle
            let new = next.insetBy(dx: pad, dy: pad)
            model.rectangle = new
            if kind.isBubble, old.width > 0, old.height > 0 {
                let sx = new.width / old.width * (flip.x ? -1 : 1), sy = new.height / old.height * (flip.y ? -1 : 1)
                model.pointy = CGPoint(x: new.midX + (model.pointy.x - old.midX) * sx, y: new.midY + (model.pointy.y - old.midY) * sy)
            }
            AKExtras.place(model, on: annot)
        }
    }

    func local(_ point: CGPoint) -> CGPoint {
        tilt == 0 ? point : point.rotated(radians: -tilt, around: CGPoint(x: bounds.midX, y: bounds.midY))
    }

    func reframe(_ box: CGRect) -> CGRect {
        guard tilt != 0 else { return box }
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let moved = CGPoint(x: box.midX, y: box.midY).rotated(radians: tilt, around: center)
        return box.offsetBy(dx: moved.x - box.midX, dy: moved.y - box.midY)
    }

    @MainActor
    func widen(_ annot: Annot, handle: FrameHandle, to point: CGPoint) {
        let turn = annot.rotation
        let center = CGPoint(x: inner.midX, y: inner.midY)
        let upright = inner.turned(turn)
        let local = point.rotated(by: -turn, around: center)
        let left = [FrameHandle.minXMidY, .midXMinY].contains(handle) != (turn == 180 || turn == 270)
        let minX = left ? min(local.x, upright.maxX) : upright.minX
        let maxX = left ? upright.maxX : max(local.x, upright.minX)
        let pad = FreeTextLayout.inset * 2
        let width = max(maxX - minX, pad + 1)
        let height = FreeTextLayout.size(of: annot.attributedText, maxWidth: width - pad).height + pad
        let box = CGRect(x: left ? maxX - width : minX, y: upright.maxY - height, width: width, height: height)
        let moved = CGPoint(x: box.midX, y: box.midY).rotated(by: turn, around: center)
        annot.inner = reframe(CGRect(x: moved.x - width / 2, y: moved.y - height / 2, width: width, height: height).turned(turn))
    }

    func moving(atStart: Bool, to point: CGPoint, flags: KeyModifiers) -> (start: CGPoint, end: CGPoint)? {
        guard let line else { return nil }
        let center = CGPoint(x: (line.start.x + line.end.x) / 2, y: (line.start.y + line.end.y) / 2)
        let anchor = flags.contains(.option) ? center : atStart ? line.end : line.start
        var point = point
        if flags.contains(.shift) {
            let angle = (atan2(point.y - anchor.y, point.x - anchor.x) / (.pi / 4)).rounded() * (.pi / 4)
            let length = hypot(point.x - anchor.x, point.y - anchor.y)
            point = CGPoint(x: anchor.x + length * cos(angle), y: anchor.y + length * sin(angle))
        }
        let other = flags.contains(.option) ? CGPoint(x: 2 * center.x - point.x, y: 2 * center.y - point.y) : anchor
        return atStart ? (point, other) : (other, point)
    }

    var extent: CGRect {
        line.map { CGRect(bounding: [$0.start, $0.end]) } ?? bounds
    }

    @MainActor
    func apply(to annot: Annot, line next: (start: CGPoint, end: CGPoint)) {
        let old = extent
        let new = CGRect(bounding: [next.start, next.end])
        annot.line = next
        annot.rect = CGRect(
            x: new.minX - (old.minX - bounds.minX),
            y: new.minY - (old.minY - bounds.minY),
            width: new.width + bounds.width - old.width,
            height: new.height + bounds.height - old.height
        )
        if MeasureArt.isMeasurement(annot) {
            MeasureArt.remeasure(annot)
        }
    }

    private func _vertices(in next: CGRect) -> [CGPoint] {
        let box = CGRect(bounding: vertices)
        let fx = box.width > 0 ? max(next.width - bounds.width + box.width, 0) / box.width : 1
        let fy = box.height > 0 ? max(next.height - bounds.height + box.height, 0) / box.height : 1
        let origin = CGPoint(x: next.minX + box.minX - bounds.minX, y: next.minY + box.minY - bounds.minY)
        return vertices.map { CGPoint(x: origin.x + ($0.x - box.minX) * fx, y: origin.y + ($0.y - box.minY) * fy) }
    }
}

extension Annot {
    var isEditable: Bool {
        !["Popup", "Widget", "Link"].contains(subtype)
    }

    var isResizable: Bool {
        !["Text", "FileAttachment", "Sound"].contains(subtype) && !isFrozen
    }
}
