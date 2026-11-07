import CoreGraphics

enum Paint {
    // file keeps page valid after renderer evicts its batch
    case page(CGPDFPage, file: CGPDFDocument?)
    case art((CGContext) -> Void)

    init(_ page: CGPDFPage) {
        self = .page(page, file: page.document)
    }

    var isPortable: Bool {
        if case .page = self { true } else { false }
    }

    func draw(in context: CGContext) {
        switch self {
        case let .page(page, _):
            AppearanceRenderer.draw(page, in: context)
        case let .art(draw):
            draw(context)
        }
    }
}

struct Sketch {
    let origin: CGPoint
    let map: CGAffineTransform
    let crop: CGRect
    let paints: [Paint]

    var isPortable: Bool {
        paints.allSatisfy(\.isPortable)
    }

    func draw(in context: CGContext) {
        context.translateBy(x: -origin.x, y: -origin.y)
        context.concatenate(map)
        context.saveGState()
        context.clip(to: crop)
        for paint in paints {
            context.saveGState()
            paint.draw(in: context)
            context.restoreGState()
        }
        context.restoreGState()
    }
}

struct Backing: Sendable {
    let width: Int
    let height: Int
    let scale: CGFloat
    let extent: CGFloat
    let space: CGColorSpace

    func context() -> CGContext? {
        guard let context = CGContext.render(width: width, height: height, space: space, alpha: true) else { return nil }
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: 0, y: -extent)
        return context
    }
}
