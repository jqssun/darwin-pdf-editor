import AppKit
import PDFKit

enum SignatureType: Int {
    case mine = 1
    case customer = 2
}

protocol Art {
    func draw(in rect: CGRect, context: CGContext)
}

protocol Signature: NSObject, NSSecureCoding, Art {
    var uid: String { get }
    var size: CGSize { get }
    var pdfScale: CGFloat { get }
}

enum SignatureDefaults {
    static let width: CGFloat = 1.5
    static let pdfScale: CGFloat = 36
    static let palette: [NSColor] = [
        NSColor(srgbRed: 28 / 255, green: 53 / 255, blue: 175 / 255, alpha: 1),
        NSColor(srgbRed: 92 / 255, green: 25 / 255, blue: 118 / 255, alpha: 1),
        .black
    ]
    static let fontSize: CGFloat = 12
}

extension Signature {
    func fit(in rect: CGRect) -> CGAffineTransform {
        guard size.width > 0, size.height > 0 else { return .identity }
        let k = min(rect.width / size.width, rect.height / size.height)
        return CGAffineTransform(translationX: rect.midX - size.width * k / 2, y: rect.midY - size.height * k / 2).scaledBy(x: k, y: k)
    }

    func thumbnail(height: CGFloat) -> NSImage {
        let ratio = size.height > 0 ? size.width / size.height : 1
        let box = CGSize(width: max(1, height * ratio), height: height)
        return NSImage(size: box, flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            self.draw(in: rect, context: context)
            return true
        }
    }
}

struct InkPoint: Equatable {
    var x: CGFloat
    var y: CGFloat
    var width: CGFloat

    var point: CGPoint {
        CGPoint(x: x, y: y)
    }
}

final class InkSignature: NSObject, Signature {
    static var supportsSecureCoding: Bool {
        true
    }

    let paths: [[InkPoint]]
    let size: CGSize
    let color: NSColor
    let width: CGFloat
    let pdfScale: CGFloat
    let uid: String

    init(
        paths: [[InkPoint]],
        size: CGSize,
        color: NSColor,
        width: CGFloat = SignatureDefaults.width,
        pdfScale: CGFloat = SignatureDefaults.pdfScale,
        uid: String = UUID().uuidString
    ) {
        self.paths = paths
        self.size = size
        self.color = color
        self.width = width
        self.pdfScale = pdfScale
        self.uid = uid
    }

    convenience init?(strokes: [[InkPoint]], color: NSColor) {
        let points = strokes.flatMap(\.self)
        guard let pad = points.map(\.width).max().map({ $0 / 2 + 1 }) else { return nil }
        let minX = points.map(\.x).min()! - pad, minY = points.map(\.y).min()! - pad
        let maxX = points.map(\.x).max()! + pad, maxY = points.map(\.y).max()! + pad
        let moved = strokes.map { $0.map { InkPoint(x: $0.x - minX, y: $0.y - minY, width: $0.width) } }
        self.init(paths: moved, size: CGSize(width: maxX - minX, height: maxY - minY), color: color)
    }

    required init?(coder: NSCoder) {
        guard let raw = coder
            .decodeObject(of: [NSArray.self, NSDictionary.self, NSString.self, NSNumber.self], forKey: "paths") as? [[[String: Double]]],
            let color = coder.decodeObject(of: NSColor.self, forKey: "color"),
            let uid = coder.decodeObject(of: NSString.self, forKey: "uid") as String? else { return nil }
        paths = raw.map { $0.map { InkPoint(x: $0["x"] ?? 0, y: $0["y"] ?? 0, width: $0["width"] ?? SignatureDefaults.width) } }
        size = coder.decodeSize(forKey: "size")
        self.color = color
        width = coder.decodeDouble(forKey: "width")
        pdfScale = coder.decodeDouble(forKey: "pdfScale")
        self.uid = uid
    }

    func encode(with coder: NSCoder) {
        let raw = paths.map { $0.map { ["x": Double($0.x), "y": Double($0.y), "width": Double($0.width)] } }
        coder.encode(raw as NSArray, forKey: "paths")
        coder.encode(size, forKey: "size")
        coder.encode(color, forKey: "color")
        coder.encode(Double(width), forKey: "width")
        coder.encode(Double(pdfScale), forKey: "pdfScale")
        coder.encode(uid as NSString, forKey: "uid")
    }

    func draw(in rect: CGRect, context: CGContext) {
        let transform = fit(in: rect)
        Self.stroke(
            paths.map { $0.map { InkPoint(point: $0.point.applying(transform), width: $0.width * transform.a) } },
            color: color,
            in: context
        )
    }

    static func stroke(_ strokes: [[InkPoint]], color: NSColor, in context: CGContext) {
        context.saveGState()
        context.setStrokeColor(color.cgColor)
        context.setFillColor(color.cgColor)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        for stroke in strokes {
            if stroke.count == 1, let dot = stroke.first {
                context.fillEllipse(in: CGRect(x: dot.x - dot.width / 2, y: dot.y - dot.width / 2, width: dot.width, height: dot.width))
            }
            // one path for even width so translucent joints don't double up
            if let first = stroke.first, stroke.count > 1, stroke.allSatisfy({ $0.width == first.width }) {
                context.setLineWidth(first.width)
                context.addLines(between: stroke.map(\.point))
                context.strokePath()
                continue
            }
            for (a, b) in zip(stroke, stroke.dropFirst()) {
                context.setLineWidth((a.width + b.width) / 2)
                context.move(to: a.point)
                context.addLine(to: b.point)
                context.strokePath()
            }
        }
        context.restoreGState()
    }
}

extension InkPoint {
    init(point: CGPoint, width: CGFloat) {
        self.init(x: point.x, y: point.y, width: width)
    }
}

final class TextSignature: NSObject, Signature {
    static var supportsSecureCoding: Bool {
        true
    }

    let name: String
    let fontName: String
    let fontSize: CGFloat
    let color: NSColor
    let pdfScale: CGFloat
    let uid: String

    init(
        name: String,
        fontName: String,
        color: NSColor,
        fontSize: CGFloat = SignatureDefaults.fontSize,
        pdfScale: CGFloat = SignatureDefaults.pdfScale,
        uid: String = UUID().uuidString
    ) {
        self.name = name
        self.fontName = fontName
        self.fontSize = fontSize
        self.color = color
        self.pdfScale = pdfScale
        self.uid = uid
    }

    required init?(coder: NSCoder) {
        guard let name = coder.decodeObject(of: NSString.self, forKey: "name") as String?,
              let font = coder.decodeObject(of: NSString.self, forKey: "fontName") as String?,
              let color = coder.decodeObject(of: NSColor.self, forKey: "color"),
              let uid = coder.decodeObject(of: NSString.self, forKey: "uid") as String? else { return nil }
        self.name = name
        fontName = font
        fontSize = coder.decodeDouble(forKey: "fontSize")
        self.color = color
        pdfScale = coder.decodeDouble(forKey: "pdfScale")
        self.uid = uid
    }

    func encode(with coder: NSCoder) {
        coder.encode(name as NSString, forKey: "name")
        coder.encode(fontName as NSString, forKey: "fontName")
        coder.encode(Double(fontSize), forKey: "fontSize")
        coder.encode(color, forKey: "color")
        coder.encode(Double(pdfScale), forKey: "pdfScale")
        coder.encode(uid as NSString, forKey: "uid")
    }

    var size: CGSize {
        let line = _line(size: fontSize)
        let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        return CGSize(width: ceil(bounds.width) + 2, height: ceil(bounds.height) + 2)
    }

    func draw(in rect: CGRect, context: CGContext) {
        let transform = fit(in: rect)
        let line = _line(size: fontSize)
        let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        context.saveGState()
        context.concatenate(transform)
        context.textMatrix = .identity
        context.textPosition = CGPoint(x: 1 - bounds.minX, y: 1 - bounds.minY)
        CTLineDraw(line, context)
        context.restoreGState()
    }

    private func _line(size: CGFloat) -> CTLine {
        let font = NSFont(name: fontName, size: size) ?? .systemFont(ofSize: size)
        return CTLineCreateWithAttributedString(NSAttributedString(string: name, attributes: [.font: font, .foregroundColor: color]))
    }
}

final class ImageSignature: NSObject, Signature {
    static var supportsSecureCoding: Bool {
        true
    }

    let image: CGImage
    let pdfScale: CGFloat
    let uid: String

    init(image: CGImage, pdfScale: CGFloat = SignatureDefaults.pdfScale, uid: String = UUID().uuidString) {
        self.image = image
        self.pdfScale = pdfScale
        self.uid = uid
    }

    required init?(coder: NSCoder) {
        guard let data = coder.decodeObject(of: NSData.self, forKey: "imageData") as Data?,
              let image = NSBitmapImageRep(data: data)?.cgImage,
              let uid = coder.decodeObject(of: NSString.self, forKey: "uid") as String? else { return nil }
        self.image = image
        pdfScale = coder.decodeDouble(forKey: "pdfScale")
        self.uid = uid
    }

    func encode(with coder: NSCoder) {
        coder.encode(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) as NSData?, forKey: "imageData")
        coder.encode(Double(pdfScale), forKey: "pdfScale")
        coder.encode(uid as NSString, forKey: "uid")
    }

    var size: CGSize {
        CGSize(width: image.width, height: image.height)
    }

    func draw(in rect: CGRect, context: CGContext) {
        context.saveGState()
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(origin: .zero, size: size).applying(fit(in: rect)))
        context.restoreGState()
    }
}

enum Mark: String, Art, CaseIterable {
    case checkmark = "Checkmark"
    case cross = "Cross"

    func draw(in rect: CGRect, context: CGContext) {
        let side = min(rect.width, rect.height)
        let box = CGRect(x: rect.midX - side / 2, y: rect.midY - side / 2, width: side, height: side).insetBy(
            dx: side * 0.15,
            dy: side * 0.15
        )
        context.saveGState()
        context.setStrokeColor(NSColor.black.cgColor)
        context.setLineWidth(max(1, side * 0.12))
        context.setLineCap(.round)
        context.setLineJoin(.round)
        switch self {
        case .checkmark:
            context.move(to: CGPoint(x: box.minX, y: box.minY + box.height * 0.5))
            context.addLine(to: CGPoint(x: box.minX + box.width * 0.38, y: box.minY + box.height * 0.1))
            context.addLine(to: CGPoint(x: box.maxX, y: box.maxY))
        case .cross:
            context.move(to: CGPoint(x: box.minX, y: box.minY))
            context.addLine(to: CGPoint(x: box.maxX, y: box.maxY))
            context.move(to: CGPoint(x: box.minX, y: box.maxY))
            context.addLine(to: CGPoint(x: box.maxX, y: box.minY))
        }
        context.strokePath()
        context.restoreGState()
    }
}
