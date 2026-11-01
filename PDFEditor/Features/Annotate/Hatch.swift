import AppKit
import PDFKit
import SwiftUI

extension PDFAnnotationKey {
    static let hatch = PDFAnnotationKey(rawValue: "/PDFEditorHatch")
}

extension PDFAnnotation {
    var hatch: Hatch? {
        get { (value(forAnnotationKey: .hatch) as? String).flatMap(Hatch.init(name:)) }
        set {
            if let newValue {
                setValue(newValue.name, forAnnotationKey: .hatch)
            } else {
                removeValue(forAnnotationKey: .hatch)
            }
        }
    }
}

enum HatchType: String, Codable, CaseIterable {
    case earth = "Earth"
    case stipple = "Stipple"
    case parallel = "Parallel"
    case masonry = "Masonry"
    case concrete = "Concrete"

    static let cell: CGFloat = 24

    var title: LocalizedStringKey {
        switch self {
        case .earth: "Earth"
        case .stipple: "Stipple"
        case .parallel: "Parallel"
        case .masonry: "Masonry"
        case .concrete: "Concrete"
        }
    }

    var rotates: Bool {
        self != .concrete
    }

    fileprivate var mark: (path: CGPath, filled: Bool) {
        let path = CGMutablePath()
        switch self {
        case .earth:
            for c: CGFloat in [1.85, 4.45, 7.05, 9.65] {
                path.addRect(CGRect(x: 0, y: 12 + c, width: 12, height: 0.5))
                path.addRect(CGRect(x: 12, y: c, width: 12, height: 0.5))
                path.addRect(CGRect(x: c, y: 0, width: 0.5, height: 12))
                path.addRect(CGRect(x: 12 + c, y: 12, width: 0.5, height: 12))
            }
        case .stipple:
            for a in 0 ..< 6 {
                for b in 0 ..< 6 where (a + b).isMultiple(of: 2) {
                    Self._dot(CGPoint(x: 4 * Double(a) + 0.25, y: 4 * Double(b) + 0.25), radius: 0.25, in: path)
                }
            }
        case .parallel, .masonry:
            for x: CGFloat in [4, 12, 20] {
                path.addLines(between: [CGPoint(x: x, y: 0), CGPoint(x: x, y: 24)])
                if self == .masonry {
                    path.addLines(between: [CGPoint(x: 0, y: x), CGPoint(x: 24, y: x)])
                }
            }
            return (path, false)
        case .concrete:
            Self._stones.forEach { Self._dot($0, radius: 0.5, in: path) }
            Self._grains.forEach { Self._dot($0, radius: 0.25, in: path) }
        }
        return (path, true)
    }

    private static let _stones = [
        (0.5, 23.5), (4.5, 22.5), (13.5, 22.5), (17.5, 23.5), (2.5, 13.5), (6.5, 16.5), (7.5, 19.5), (12.5, 18.5),
        (22.5, 15.5), (19.5, 19.5), (0.5, 6.5), (4.5, 10.5), (8.5, 9.5), (11.5, 5.5), (9.5, 13.5), (15.5, 13.5),
        (15.5, 8.5), (20.5, 5.5), (21.5, 1.5), (21.5, 8.5), (5.5, 2.5), (10.5, 0.5), (15.5, 1.5)
    ].map { CGPoint(x: $0, y: $1) }

    private static let _grains = [
        (4.25, 4.75), (7.25, 6.75), (3.25, 7.75), (1.25, 9.75), (1.25, 3.75), (3.25, 0.75), (4.25, 14.75), (4.25, 17.75),
        (2.25, 19.75), (1.25, 16.75), (15.25, 4.75), (18.25, 3.75), (17.25, 6.75), (19.25, 1.75), (23.25, 3.75),
        (23.25, 10.75), (19.25, 8.75), (13.25, 11.75), (17.25, 10.75), (20.25, 11.75), (21.25, 13.75), (21.25, 17.75),
        (23.75, 19.75), (16.25, 17.75), (18.25, 15.75), (17.25, 20.75), (19.25, 22.75), (22.25, 21.75), (10.25, 16.75),
        (13.25, 14.75), (7.25, 12.75), (10.25, 20.75), (11.25, 22.75), (8.25, 23.75), (10.25, 10.75), (13.25, 7.75),
        (9.25, 3.75), (13.25, 2.75)
    ].map { CGPoint(x: $0, y: $1) }

    private static func _dot(_ center: CGPoint, radius: CGFloat, in path: CGMutablePath) {
        path.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    }
}

struct Hatch: Codable, Hashable {
    let type: HatchType
    let rotation: Int

    static let defaults = [
        Hatch(.earth),
        Hatch(.stipple),
        Hatch(.parallel, rotation: 315),
        Hatch(.masonry, rotation: 315),
        Hatch(.concrete)
    ]

    init(_ type: HatchType, rotation: Int = 0) {
        self.type = type
        self.rotation = (rotation % 360 + 360) % 360
    }

    init?(name: String) {
        let parts = name.drop { $0 == "/" }.split(separator: "-")
        guard parts.count == 2, let type = HatchType(rawValue: String(parts[0])), let rotation = Int(parts[1]) else { return nil }
        self.init(type, rotation: rotation)
    }

    var name: String {
        "/\(type.rawValue)-\(rotation)"
    }

    var rotated: Hatch {
        type.rotates ? Hatch(type, rotation: rotation + 45) : self
    }

    /// tiles anchor at page origin
    func draw(clippedTo path: CGPath, color: CGColor, in context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        context.addPath(path)
        context.clip()
        context.rotate(by: CGFloat(rotation) * .pi / 180)
        let box = context.boundingBoxOfClipPath
        guard !box.isEmpty, !box.isInfinite else { return }
        let size = HatchType.cell
        let origins = stride(from: floor(box.minX / size) * size, to: box.maxX, by: size).flatMap { x in
            stride(from: floor(box.minY / size) * size, to: box.maxY, by: size).map { CGAffineTransform(translationX: x, y: $0) }
        }
        let mark = type.mark
        let tiles = CGMutablePath()
        for origin in origins {
            tiles.addPath(mark.path, transform: origin)
        }
        context.addPath(tiles)
        if mark.filled {
            context.setFillColor(color)
            context.fillPath()
        } else {
            context.setStrokeColor(color)
            context.setLineWidth(0.5)
            context.setLineCap(.butt)
            context.setLineDash(phase: 0, lengths: [])
            context.strokePath()
        }
    }

    var swatch: NSImage {
        let side: CGFloat = 16
        let image = NSImage(size: CGSize(width: side, height: side), flipped: false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.scaleBy(x: side / HatchType.cell, y: side / HatchType.cell)
            draw(
                clippedTo: CGPath(rect: CGRect(x: 0, y: 0, width: HatchType.cell, height: HatchType.cell), transform: nil),
                color: .black,
                in: context
            )
            return true
        }
        image.isTemplate = true
        return image
    }
}

extension CGContext {
    func paint(_ path: CGPath, fill: NSColor?, hatch: Hatch?, stroke: NSColor?) {
        if let fill {
            setFillColor(fill.cgColor)
            addPath(path)
            fillPath()
        }
        if let hatch, let stroke {
            hatch.draw(clippedTo: path, color: stroke.cgColor, in: self)
        }
        if let stroke {
            setStrokeColor(stroke.cgColor)
            addPath(path)
            strokePath()
        }
    }
}
