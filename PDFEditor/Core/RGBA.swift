import CoreGraphics

struct RGBA: Codable, Hashable {
    var r: Double
    var g: Double
    var b: Double
    var a: Double

    static let clear = RGBA(0, 0, 0, 0)
    static let white = RGBA(255, 255, 255)
    static let black = RGBA(0, 0, 0)
    static let red = RGBA(255, 0, 0)
    static let yellow = RGBA(255, 255, 0)
    static let noteBackground = RGBA(254, 250, 192)

    init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 255) {
        self.r = r / 255
        self.g = g / 255
        self.b = b / 255
        self.a = a / 255
    }

    init?(pdf parts: [Double], alpha: Double = 1) {
        let c = parts.map { Swift.max(0, Swift.min(1, $0)) }
        let rgb: (Double, Double, Double)? = switch c.count {
        case 1: (c[0], c[0], c[0])
        case 3: (c[0], c[1], c[2])
        case 4: ((1 - c[0]) * (1 - c[3]), (1 - c[1]) * (1 - c[3]), (1 - c[2]) * (1 - c[3]))
        default: nil
        }
        guard let rgb else { return nil }
        self.init(rgb.0 * 255, rgb.1 * 255, rgb.2 * 255, alpha * 255)
    }

    var pdf: PDFValue? {
        visible ? .array([.real(r), .real(g), .real(b)]) : nil
    }

    var cg: CGColor {
        CGColor(colorSpace: CGColorSpaceCreateDeviceRGB(), components: [r, g, b, a]) ?? CGColor(gray: 0, alpha: a)
    }

    func with(alpha: Double) -> RGBA {
        var out = self
        out.a = alpha
        return out
    }

    var visible: Bool {
        a > 0
    }

    func near(_ other: RGBA) -> Bool {
        max(abs(r - other.r), abs(g - other.g), abs(b - other.b), abs(a - other.a)) < 0.01
    }
}
