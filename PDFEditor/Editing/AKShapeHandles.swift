import CoreGraphics

enum AKShapeHandle {
    case mid, inner, count, width, pointy
}

@MainActor
extension Annot {
    func akHandles(alone: Bool) -> [(handle: AKShapeHandle, point: CGPoint)] {
        guard AKCompat.isOn else { return [] }
        if subtype == "Line" {
            guard alone, !MeasureArt.isMeasurement(self), let akArrow else { return [] }
            return [(.mid, akArrow.mid)]
        }
        guard let model = akModel, let kind = akKind, kind.isShape else { return [] }
        let rect = model.rectangle
        let flipped = model.flag("verticallyFlipped")
        switch kind {
        case .star:
            return [
                (.inner, model.starInner.last ?? CGPoint(x: rect.midX, y: rect.midY)),
                (.count, AKShapes.countSlot(model.pointCount, star: true, in: rect, flipped: flipped))
            ]
        case .polygon:
            return [(.count, AKShapes.countSlot(model.pointCount, star: false, in: rect, flipped: flipped))]
        case .speech:
            return [(.width, model.speechBase(width: model.pointyWidth).a), (.pointy, model.pointy)]
        case .thought:
            return [(.pointy, model.pointy)]
        default:
            return []
        }
    }

    func akHandle(at point: CGPoint, zoom: CGFloat, alone: Bool) -> AKShapeHandle? {
        akHandles(alone: alone).first { $0.point.distance(to: point) <= AKShapeHandles.reach / zoom }?.handle
    }

    var isEdited: Bool {
        store.original(num) != store.object(num)
    }

    var holdsAKText: Bool {
        AKCompat.isOn && ["Square", "Circle", "Line", "Stamp"].contains(subtype) && akKind?.holdsText == true
            && !MeasureArt.isMeasurement(self)
    }

    var akDraft: AKAnnotation? {
        akModel ?? (AKCompat.isOn ? akKind.map { AKExtras.fresh(self, kind: $0) } : nil)
    }

    func drag(_ handle: AKShapeHandle, to point: CGPoint) {
        guard var model = akDraft, let kind = model.kind else { return }
        let rect = model.rectangle
        let scale = model.scale
        switch handle {
        case .mid:
            guard let line else { return }
            model["startPoint"] = .point(line.start)
            model["endPoint"] = .point(line.end)
            model["midPoint"] = .point(point)
        case .inner:
            guard let inner = model.starInner.last else { return }
            model.innerRadius = AKShapes.innerRadius(at: point, toward: inner, in: rect)
        case .count:
            model.pointCount = AKShapes.count(
                at: point,
                star: kind == .star,
                in: rect,
                flipped: model.flag("verticallyFlipped"),
                current: model.pointCount
            )
        case .width:
            model.pointyWidth = AKShapes.speechWidth(at: point, model: model)
        case .pointy:
            guard let next = AKShapes.pushed(point, in: rect, outset: (30 * scale, kind == .thought ? 125 * scale : nil)) else { return }
            model.pointy = next
        }
        AKExtras.place(model, on: self)
        touch()
    }
}

extension AnnotationHit {
    static func editable(at hit: PageHit) -> Annot? {
        shape(at: hit)?.annot ?? hit.page.annots.last {
            $0.holdsAKText && AKShapeText.layout(of: $0)?.bounds.contains($0.akLocal(hit.point)) == true
        }
    }
}

enum AKShapeHandles {
    static let reach: CGFloat = 7.5

    @MainActor
    static func adorn(_ annot: Annot, alone: Bool, counting: Bool, zoom: CGFloat, in context: CGContext) {
        let model = annot.akModel
        if counting, let rect = model?.rectangle { guide(rect, zoom: zoom, in: context) }
        if let rect = model?.rectangle, model?.flag("textIsClipped") == true {
            overflow(at: CGPoint(x: rect.midX, y: rect.minY), zoom: zoom, in: context)
        }
        draw(annot.akHandles(alone: alone).map(\.point), zoom: zoom, in: context)
    }

    static func draw(_ points: [CGPoint], zoom: CGFloat, in context: CGContext) {
        guard !points.isEmpty else { return }
        context.saveGState()
        context.setFillColor(PlatformColor.green.cgColor)
        context.setStrokeColor(PlatformColor.black.cgColor)
        context.setLineWidth(0.5 / zoom)
        for point in points {
            let dot = CGRect(x: point.x - 3 / zoom, y: point.y - 3 / zoom, width: 6 / zoom, height: 6 / zoom)
            context.fillEllipse(in: dot)
            context.strokeEllipse(in: dot)
        }
        context.restoreGState()
    }

    static func guide(_ rect: CGRect, zoom: CGFloat, in context: CGContext) {
        let k = (1 - AKShapes.handleFactor) / 2
        context.saveGState()
        context.setStrokeColor(CGColor(gray: 0.6, alpha: 0.8))
        context.setLineWidth(1.5 / zoom)
        context.strokeEllipse(in: rect.insetBy(dx: rect.width * k, dy: rect.height * k))
        context.restoreGState()
    }

    static func overflow(at point: CGPoint, zoom: CGFloat, in context: CGContext) {
        let unit = 1 / zoom
        let origin = CGPoint(x: point.x - 6 * unit, y: point.y - 6 * unit)
        let box = CGRect(x: origin.x + 0.5 * unit, y: origin.y + 0.5 * unit, width: 12 * unit, height: 12 * unit)
        context.saveGState()
        context.setFillColor(PlatformColor.white.cgColor)
        context.setStrokeColor(PlatformColor.black.cgColor)
        context.setLineWidth(unit)
        context.fill(box)
        context.stroke(box)
        context.strokeLineSegments(between: [
            CGPoint(x: origin.x + 6 * unit, y: origin.y + 1.5 * unit), CGPoint(x: origin.x + 6 * unit, y: origin.y + 10.5 * unit),
            CGPoint(x: origin.x + 1.5 * unit, y: origin.y + 6 * unit), CGPoint(x: origin.x + 10.5 * unit, y: origin.y + 6 * unit)
        ])
        context.restoreGState()
    }
}
