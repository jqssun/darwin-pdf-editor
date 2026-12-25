import CoreGraphics

enum AttachmentIcon: String, CaseIterable {
    case graph = "Graph"
    case pushPin = "PushPin"
    case paperclip = "Paperclip"
    case tag = "Tag"

    private static let line: CGFloat = 0.8

    static func drawer(_ name: String?, in rect: CGRect, color: RGBA) -> (CGContext) -> Void {
        let (body, mark) = (name.flatMap(Self.init) ?? .pushPin)._art
        let bounds = body.boundingBoxOfPath.union(mark.boundingBoxOfPath).insetBy(dx: -line, dy: -line)
        let fit = CGAffineTransform(fitting: bounds, into: rect)
        return { context in
            context.saveGState()
            context.setAlpha(color.a)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            context.concatenate(fit)
            context.setFillColor(color.with(alpha: 1).cg)
            context.addPath(body)
            context.fillPath(using: .evenOdd)
            context.setStrokeColor(RGBA.black.cg)
            context.setLineWidth(line)
            context.setLineJoin(.round)
            context.addPath(body)
            context.strokePath()
            context.setFillColor(RGBA.black.cg)
            context.addPath(mark)
            context.fillPath()
            context.endTransparencyLayer()
            context.restoreGState()
        }
    }

    private var _art: (body: CGPath, mark: CGPath) {
        let body = CGMutablePath()
        let mark = CGMutablePath()
        switch self {
        case .graph:
            body.addRoundedRect(in: CGRect(x: 0, y: 0, width: 16, height: 16), cornerWidth: 2, cornerHeight: 2)
            mark.addRects([
                CGRect(x: 3, y: 3, width: 1, height: 10.5), CGRect(x: 3, y: 3, width: 10.5, height: 1),
                CGRect(x: 5.5, y: 4, width: 2, height: 3.5), CGRect(x: 8.5, y: 4, width: 2, height: 6), CGRect(x: 11.5, y: 4, width: 2, height: 8.5)
            ])
        case .pushPin:
            let tilt = CGAffineTransform(rotationAngle: -.pi / 6)
            body.addLines(between: [
                CGPoint(x: -3.5, y: 8.5), CGPoint(x: 3.5, y: 8.5), CGPoint(x: 3.5, y: 7), CGPoint(x: 2, y: 6), CGPoint(x: 2, y: 1.5),
                CGPoint(x: 4.5, y: -0.5), CGPoint(x: 4.5, y: -1.5), CGPoint(x: -4.5, y: -1.5), CGPoint(x: -4.5, y: -0.5),
                CGPoint(x: -2, y: 1.5), CGPoint(x: -2, y: 6), CGPoint(x: -3.5, y: 7)
            ], transform: tilt)
            body.closeSubpath()
            mark.addLines(between: [CGPoint(x: -0.6, y: -1.5), CGPoint(x: 0.6, y: -1.5), CGPoint(x: 0, y: -9)], transform: tilt)
            mark.closeSubpath()
        case .paperclip:
            let wire = CGMutablePath()
            let tilt = CGAffineTransform(rotationAngle: -.pi * 2 / 9)
            wire.move(to: CGPoint(x: 7.2, y: 5), transform: tilt)
            wire.addArc(center: CGPoint(x: 5.4, y: 16), radius: 1.8, startAngle: 0, endAngle: .pi, clockwise: false, transform: tilt)
            wire.addArc(center: CGPoint(x: 7.2, y: 3.6), radius: 3.6, startAngle: .pi, endAngle: 0, clockwise: false, transform: tilt)
            wire.addArc(center: CGPoint(x: 5.4, y: 16), radius: 5.4, startAngle: 0, endAngle: .pi, clockwise: false, transform: tilt)
            wire.addLine(to: CGPoint(x: 0, y: 6), transform: tilt)
            body.addPath(wire.copy(strokingWithWidth: 2.2, lineCap: .round, lineJoin: .round, miterLimit: 10))
        case .tag:
            let tilt = CGAffineTransform(rotationAngle: .pi / 4)
            body.addLines(between: [CGPoint(x: -4, y: -7), CGPoint(x: 4, y: -7), CGPoint(x: 4, y: 3), CGPoint(x: 0, y: 7.5), CGPoint(x: -4, y: 3)], transform: tilt)
            body.closeSubpath()
            body.addEllipse(in: CGRect(x: -1.4, y: 1.6, width: 2.8, height: 2.8), transform: tilt)
        }
        return (body, mark)
    }
}

extension CGAffineTransform {
    init(fitting bounds: CGRect, into box: CGRect) {
        let scale = min(box.width / bounds.width, box.height / bounds.height)
        self = CGAffineTransform(translationX: box.midX, y: box.midY).scaledBy(x: scale, y: scale).translatedBy(x: -bounds.midX, y: -bounds.midY)
    }
}
