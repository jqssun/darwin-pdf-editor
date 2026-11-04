import CoreGraphics

@MainActor
enum AnnotationHit {
    static let managed: Set = [
        "Square", "Circle", "Line", "Ink", "Stamp", "FreeText", "Polygon", "PolyLine", "Squiggly", "Caret", "FileAttachment", "Redact"
    ]

    struct Gate {
        let stroke: Bool
        let fill: Bool

        init(_ annot: Annot) {
            switch annot.subtype {
            case "FreeText":
                stroke = annot.hasBorder && annot.borderWidth > 0 && (annot.stroke?.a ?? 0) > 0
                fill = (annot.fill?.a ?? 0) > 0
            case "Square", "Circle", "Polygon", "PolyLine", "Line":
                stroke = (annot.stroke?.a ?? 0) > 0
                fill = (annot.fill?.a ?? 0) > 0
            default:
                stroke = true
                fill = true
            }
        }

        var clear: Bool {
            !stroke && !fill
        }
    }

    static func border(_ annot: Annot, at point: CGPoint, zoom: CGFloat) -> Bool {
        let band = max(20 / zoom, annot.borderWidth)
        switch annot.subtype {
        case "Square", "Circle", "Polygon", "PolyLine":
            return _band(AnnotationArt.outline(annot), band).contains(point)
        case "Line":
            guard let line = annot.line else { return false }
            let path = CGMutablePath()
            path.move(to: line.start)
            path.addLine(to: line.end)
            return _band(path, band).contains(point)
        case "FreeText":
            let box = annot.inner
            guard Gate(annot).stroke else { return box.contains(point) }
            let edge = box.insetBy(dx: annot.borderWidth / 2, dy: annot.borderWidth / 2)
            return _band(CGPath(rect: edge, transform: nil), band).contains(point)
        default:
            return false
        }
    }

    static func inside(_ annot: Annot, at point: CGPoint) -> Bool {
        switch annot.subtype {
        case "Square", "Circle", "Polygon":
            return AnnotationArt.outline(annot).contains(point)
        case "Squiggly", "Redact":
            let quads = annot.quads
            guard !quads.isEmpty else { return annot.rect.contains(point) }
            return quads.contains { quad in
                let path = CGMutablePath()
                path.addLines(between: quad.points)
                path.closeSubpath()
                return path.contains(point)
            }
        case "Ink", "Stamp", "Caret", "FileAttachment":
            return annot.rect.contains(point)
        default:
            return false
        }
    }

    static func text(_ annot: Annot, at point: CGPoint) -> Bool {
        let inner = annot.inner
        let turn = annot.rotation
        let box = inner.turned(turn).insetBy(dx: FreeTextLayout.inset, dy: FreeTextLayout.inset)
        let local = point.rotated(by: -turn, around: CGPoint(x: inner.midX, y: inner.midY))
        guard box.contains(local) else { return false }
        let text = annot.attributedText
        return text.length == 0 || FreeTextLayout.used(text, in: box).contains(local)
    }

    static func shape(at hit: PageHit, text: Bool = true) -> (annot: Annot, onText: Bool)? {
        guard hit.page.cropBox.contains(hit.point) else { return nil }
        let slack = 9 * 1.25 / hit.zoom
        for annot in hit.page.annots.reversed() where annot.isManaged && annot.rect.insetBy(dx: -slack, dy: -slack).contains(hit.point) {
            let words = text && onText(annot, at: hit.point)
            let edge = !words && border(annot, at: hit.point, zoom: hit.zoom)
            let within = !words && !edge && inside(annot, at: hit.point)
            guard words || edge || within else { continue }
            let gate = Gate(annot)
            return words || edge && (gate.stroke || gate.clear) || within && (gate.fill || gate.clear) ? (annot, words) : nil
        }
        return nil
    }

    static func onText(_ annot: Annot, at point: CGPoint) -> Bool {
        annot.subtype == "FreeText" && text(annot, at: point)
    }

    static func top(at hit: PageHit) -> Annot? {
        guard hit.page.cropBox.contains(hit.point) else { return nil }
        return hit.page.annots.last { $0.isVisible && $0.rect.contains(hit.point) }
    }

    static func pill(_ rect: CGRect) -> CGPath {
        let radius = min(rect.width, rect.height) * 0.1
        return CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    private static func _band(_ path: CGPath, _ width: CGFloat) -> CGPath {
        path.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 10)
    }
}

@MainActor
extension Annot {
    private static let handleOrder: [FrameHandle] = [.maxXMinY, .maxXMaxY, .minXMinY, .minXMaxY, .minXMidY, .midXMinY, .midXMaxY, .maxXMidY]

    var isManaged: Bool {
        isVisible && AnnotationHit.managed.contains(subtype)
    }

    var selectionFrame: CGRect {
        subtype == "FreeText" ? inner : rect
    }

    var handles: [FrameHandle] {
        switch subtype {
        case "FreeText": rotation % 180 == 0 ? [.maxXMidY, .minXMidY] : [.midXMaxY, .midXMinY]
        case "Line": []
        default: isResizable ? Self.handleOrder : []
        }
    }
}

extension CGPoint {
    func rotated(by degrees: Int, around center: CGPoint) -> CGPoint {
        let angle = CGFloat(degrees) * .pi / 180
        let dx = x - center.x, dy = y - center.y
        return CGPoint(x: center.x + dx * cos(angle) - dy * sin(angle), y: center.y + dx * sin(angle) + dy * cos(angle))
    }
}
