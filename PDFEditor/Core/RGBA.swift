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
    static let orange = RGBA(255, 128, 0)
    static let green = RGBA(0, 255, 0)
    static let violet = RGBA(162, 44, 255)

    init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 255) {
        self.r = r / 255
        self.g = g / 255
        self.b = b / 255
        self.a = a / 255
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
