import CoreGraphics
import Foundation

struct DefaultAppearance {
    static let standard = ["Helv": "Helvetica", "TiRo": "Times-Roman", "Cour": "Courier", "Symb": "Symbol", "ZaDb": "ZapfDingbats"]

    var font = "Helv"
    var size: CGFloat = 0
    var components: [Double] = [0]
    var matrix: CGAffineTransform?
    private var rest: [ContentOp] = []

    init(_ string: String) {
        for op in (try? ContentStream.ops(Data(string.utf8))) ?? [] {
            let numbers = op.operands.compactMap(\.number)
            switch op.name {
            case "Tf":
                if let name = op.operands.first?.name { font = name }
                size = numbers.last.map { CGFloat($0) } ?? 0
            case "g" where numbers.count == 1, "rg" where numbers.count == 3, "k" where numbers.count == 4:
                components = numbers
            case "Tm" where numbers.count == 6:
                matrix = CGAffineTransform(pdf: numbers)
            default:
                rest.append(op)
            }
        }
    }

    var color: CGColor {
        Self.color(components) ?? CGColor(gray: 0, alpha: 1)
    }

    var string: String {
        var parts = [String(decoding: PDFValue.name(font).serialized, as: UTF8.self), PDFValue.format(size), "Tf"]
        parts += rest.flatMap { op in op.operands.map { String(decoding: $0.serialized, as: UTF8.self) } + [op.name] }
        if let matrix { parts += [matrix.operands, "Tm"] }
        parts.append(Self.paint(components) ?? "0 g")
        return parts.joined(separator: " ")
    }

    static func paint(_ parts: [Double], stroke: Bool = false) -> String? {
        guard let op = [1: "g", 3: "rg", 4: "k"][parts.count] else { return nil }
        return (parts.map { PDFValue.format($0) } + [stroke ? op.uppercased() : op]).joined(separator: " ")
    }

    init(font: String, size: CGFloat, color: RGBA) {
        self.font = font
        self.size = size
        components = [color.r, color.g, color.b]
    }

    func font(size: CGFloat, resources: PDFValue?, in store: PDFObjects) -> PlatformFont {
        let base = store.lookup(resources, "Font", font, "BaseFont").name ?? Self.standard[font] ?? font
        return FontResolver.font(named: base, size: size) ?? .systemFont(ofSize: size)
    }

    static func color(_ parts: [Double]) -> CGColor? {
        let c = parts.map { CGFloat(min(max($0, 0), 1)) }
        let space: CGColorSpace? = switch c.count {
        case 1: CGColorSpaceCreateDeviceGray()
        case 3: CGColorSpaceCreateDeviceRGB()
        case 4: CGColorSpaceCreateDeviceCMYK()
        default: nil
        }
        return space.flatMap { CGColor(colorSpace: $0, components: c + [1]) }
    }
}
