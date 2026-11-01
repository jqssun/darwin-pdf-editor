import AppKit
import SwiftUI

enum AnnotateTool: String, CaseIterable {
    case highlight, underline, strikeout
    case pen, eraser, text, shapes
    case note, stamp, signature

    var title: LocalizedStringKey {
        switch self {
        case .highlight: "Highlight"
        case .underline: "Underline"
        case .strikeout: "Strikeout"
        case .pen: "Pen"
        case .eraser: "Eraser"
        case .text: "Text"
        case .shapes: "Shapes"
        case .note: "Note"
        case .stamp: "Stamp"
        case .signature: "Signature"
        }
    }

    var help: LocalizedStringKey {
        switch self {
        case .highlight: "Highlight Tool"
        case .underline: "Underline Tool"
        case .strikeout: "Strikeout Tool"
        case .pen: "Pen Tool"
        case .eraser: "Eraser Tool"
        case .text: "Text Tool"
        case .shapes: "Shapes Tool"
        case .note: "Note Tool"
        case .stamp: "Stamp Tool"
        case .signature: "Signature Tool"
        }
    }

    var symbol: String {
        switch self {
        case .highlight: "highlighter"
        case .underline: "underline"
        case .strikeout: "strikethrough"
        case .pen: "pencil.tip"
        case .eraser: "eraser"
        case .text: "character.textbox"
        case .shapes: "square.on.circle"
        case .note: "note.text"
        case .stamp: "seal"
        case .signature: "signature"
        }
    }
}

enum AnnotateGroup: CaseIterable {
    case markup, draw, note

    var tools: [AnnotateTool] {
        switch self {
        case .markup: [.highlight, .underline, .strikeout]
        case .draw: [.pen, .eraser, .text, .shapes]
        case .note: [.note, .stamp, .signature]
        }
    }
}

enum UnderlineStyle: String, CaseIterable {
    case straight, squiggly

    var title: LocalizedStringKey {
        switch self {
        case .straight: "Underline"
        case .squiggly: "Squiggly"
        }
    }
}

enum ShapeKind: String, CaseIterable {
    case rect, ellipse, polyline, polygon, line, arrow, doubleArrow

    var title: LocalizedStringKey {
        switch self {
        case .rect: "Rectangle"
        case .ellipse: "Oval"
        case .polyline: "Polyline"
        case .polygon: "Polygon"
        case .line: "Line"
        case .arrow: "Arrow"
        case .doubleArrow: "Double Arrow"
        }
    }

    var symbol: String {
        switch self {
        case .rect: "rectangle"
        case .ellipse: "oval"
        case .polyline: "point.3.connected.trianglepath.dotted"
        case .polygon: "pentagon"
        case .line: "line.diagonal"
        case .arrow: "arrow.up.right"
        case .doubleArrow: "arrow.up.left.and.arrow.down.right"
        }
    }

    var params: ToolKind {
        switch self {
        case .rect: .rect
        case .ellipse: .ellipse
        case .polyline: .polyline
        case .polygon: .polygon
        case .line: .line
        case .arrow, .doubleArrow: .arrow
        }
    }
}

enum BorderStyle: String, Codable, CaseIterable {
    case solid, dotted, shortDashed, mediumDashed, dashDotted, cloud

    var dash: [CGFloat] {
        switch self {
        case .solid, .cloud: []
        case .dotted: [2, 2]
        case .shortDashed: [4, 4]
        case .mediumDashed: [8, 8]
        case .dashDotted: [8, 6, 1, 6]
        }
    }

    init(dash: [CGFloat]) {
        self = Self.allCases.first { $0.dash == dash } ?? .solid
    }

    var title: LocalizedStringKey {
        switch self {
        case .solid: "Solid"
        case .dotted: "Dotted"
        case .shortDashed: "Short Dashed"
        case .mediumDashed: "Medium Dashed"
        case .dashDotted: "Dash Dotted"
        case .cloud: "Cloud"
        }
    }
}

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

    init(_ color: NSColor) {
        let rgb = color.usingColorSpace(.deviceRGB) ?? .black
        r = rgb.redComponent
        g = rgb.greenComponent
        b = rgb.blueComponent
        a = rgb.alphaComponent
    }

    var ns: NSColor {
        NSColor(deviceRed: r, green: g, blue: b, alpha: a)
    }

    var visible: Bool {
        a > 0
    }

    func near(_ other: RGBA) -> Bool {
        max(abs(r - other.r), abs(g - other.g), abs(b - other.b), abs(a - other.a)) < 0.01
    }

    var components: [NSNumber] {
        [r, g, b].map { NSNumber(value: $0) }
    }

    init?(components: Any?, alpha: Any? = nil) {
        guard let values = (components as? [Any])?.compactMap(Self._double), values.count == 3 else { return nil }
        self.init(values[0] * 255, values[1] * 255, values[2] * 255, (alpha.flatMap(Self._double) ?? 1) * 255)
    }

    private static func _double(_ value: Any) -> Double? {
        switch value {
        case let number as NSNumber: number.doubleValue
        case let text as String: Double(text)
        default: nil
        }
    }
}

struct Palette {
    let colors: [RGBA]
    let custom: RGBA?

    static let highlight = Palette(colors: [.yellow, .red, .orange, .green], custom: .violet)
    static let markup = Palette(colors: [.red, RGBA(0, 52, 146), RGBA(0, 128, 64), .orange], custom: .violet)
    static let ink = Palette(colors: [.red, .black, RGBA(0, 128, 64), .orange], custom: .violet)
    static let stroke = Palette(colors: [.red, .black, RGBA(0, 52, 146), RGBA(0, 128, 64)], custom: .orange)
    static let shape = Palette(colors: [.clear, .red, .black, RGBA(0, 128, 64)], custom: .violet)
    static let fill = Palette(colors: [.clear, .white, RGBA(180, 180, 180), RGBA(190, 255, 190)], custom: RGBA(173, 210, 255))
    static let note = Palette(
        colors: [
            RGBA(255, 248, 147),
            RGBA(255, 181, 174),
            RGBA(247, 218, 174),
            RGBA(210, 230, 185),
            RGBA(173, 197, 250),
            RGBA(171, 141, 246),
            RGBA(214, 214, 214)
        ],
        custom: nil
    )
    static let noteBackground = RGBA(254, 250, 192)
}

enum ToolKind: String, CaseIterable {
    case highlight, underline, squiggly, strikeout
    case pen, eraser, text
    case rect, ellipse, polygon, polyline, line, arrow, note
    case formText, date

    var palette: Palette? {
        switch self {
        case .highlight: .highlight
        case .underline, .squiggly, .strikeout: .markup
        case .pen: .ink
        case .text, .polyline, .line, .arrow: .stroke
        case .rect, .ellipse, .polygon: .shape
        case .note: .note
        case .eraser, .formText, .date: nil
        }
    }

    var fillPalette: Palette? {
        switch self {
        case .rect, .ellipse, .polygon, .text: .fill
        default: nil
        }
    }

    var hasWidth: Bool {
        [.pen, .rect, .ellipse, .polygon, .polyline, .line, .arrow].contains(self)
    }

    var hasOpacity: Bool {
        [.rect, .ellipse, .polygon, .polyline, .line].contains(self)
    }

    var hasBorder: Bool {
        [.rect, .ellipse, .polygon, .polyline, .line, .arrow].contains(self)
    }

    var hasCloud: Bool {
        [.rect, .ellipse, .polygon, .polyline].contains(self)
    }

    var hasHatch: Bool {
        [.rect, .ellipse, .polygon].contains(self)
    }

    var isVertex: Bool {
        [.polygon, .polyline].contains(self)
    }

    var borders: [BorderStyle] {
        hasCloud ? BorderStyle.allCases : BorderStyle.allCases.filter { $0 != .cloud }
    }

    var defaults: ToolParams {
        switch self {
        case .note: ToolParams(color: RGBA(252, 245, 164), custom: .violet)
        case .rect, .ellipse, .polygon: ToolParams(color: Palette.shape.colors[1], custom: .violet)
        case .formText, .date: ToolParams(color: .black, custom: .violet)
        default: ToolParams(color: palette?.colors[0] ?? .black, custom: palette?.custom ?? .violet)
        }
    }
}

struct ToolParams: Codable, Equatable {
    var color: RGBA
    var custom: RGBA
    var fill = RGBA.clear
    var fillCustom = Palette.fill.custom ?? .clear
    var width = 3.0
    var opacity = 1.0
    var font = "Helvetica"
    var fontSize = 12.0
    var bold = false
    var italic = false
    var underline = false
    var strike = false
    var alignment = TextAlign.left
    var border = BorderStyle.solid
    var radius = 10.0
    var variable = true
    var hatch: Hatch?

    static let widths: [Double] = [1, 3, 6, 9, 12, 15, 18]
    static let opacities: [Double] = [0.25, 0.5, 0.75, 1]

    var nsFont: NSFont {
        let traits: NSFontTraitMask = [bold ? .boldFontMask : [], italic ? .italicFontMask : []]
        return NSFontManager.shared.font(withFamily: font, traits: traits, weight: 5, size: fontSize)
            ?? NSFont(name: font, size: fontSize) ?? .systemFont(ofSize: fontSize)
    }

    var cloud: Double? {
        border == .cloud ? Cloud.intensity : nil
    }
}

@MainActor
final class AnnotateSettings: ObservableObject {
    static let shared = AnnotateSettings(defaults: .standard)
    static let prefix = "toolbarToolParameters_"

    let defaults: UserDefaults
    @Published private var params: [ToolKind: ToolParams] = [:]
    @Published var underline: UnderlineStyle {
        didSet { defaults.set(underline.rawValue, forKey: "lastUsedUnderlineStyle") }
    }

    @Published var shape: ShapeKind {
        didSet { defaults.set(shape.rawValue, forKey: "lastUsedDrawShapeType") }
    }

    @Published var stamp: StampChoice {
        didSet { _store(stamp, key: "lastUsedStamp") }
    }

    @Published var customStamps: [StampStyle] {
        didSet { _store(customStamps, key: "customStamps") }
    }

    @Published var hatches: [Hatch] {
        didSet { _store(hatches, key: "lastUsedHatchPatterns") }
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        underline = defaults.string(forKey: "lastUsedUnderlineStyle").flatMap(UnderlineStyle.init) ?? .straight
        shape = defaults.string(forKey: "lastUsedDrawShapeType").flatMap(ShapeKind.init) ?? .rect
        stamp = Self._load(StampChoice.self, key: "lastUsedStamp", from: defaults) ?? .text(StampStyle.standard[0])
        customStamps = Self._load([StampStyle].self, key: "customStamps", from: defaults) ?? []
        hatches = Self._load([Hatch].self, key: "lastUsedHatchPatterns", from: defaults) ?? Hatch.defaults
        for kind in ToolKind.allCases {
            params[kind] = Self._load(ToolParams.self, key: Self.prefix + kind.rawValue, from: defaults) ?? kind.defaults
        }
    }

    subscript(kind: ToolKind) -> ToolParams {
        get { params[kind] ?? kind.defaults }
        set {
            params[kind] = newValue
            _store(newValue, key: Self.prefix + kind.rawValue)
        }
    }

    var author: String {
        if let name = defaults.string(forKey: "authorName"), !name.isEmpty { return name }
        return NSFullUserName().isEmpty ? NSUserName() : NSFullUserName()
    }

    private func _store(_ value: some Encodable, key: String) {
        defaults.set(try? JSONEncoder().encode(value), forKey: key)
    }

    private static func _load<T: Decodable>(_ type: T.Type, key: String, from defaults: UserDefaults) -> T? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }
}
