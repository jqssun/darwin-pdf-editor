import PDFKit
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

enum AnnotationsTool: String, CaseIterable {
    case highlight, underline, strikethrough
    case pen, eraser, text, shapes
    case note, stamp, link

    var title: String {
        switch self {
        case .highlight: String(localized: "Highlight")
        case .underline: String(localized: "Underline")
        case .strikethrough: String(localized: "Strikethrough")
        case .pen: String(localized: "Pen")
        case .eraser: String(localized: "Eraser")
        case .text: String(localized: "Text")
        case .shapes: String(localized: "Shapes")
        case .note: String(localized: "Note")
        case .stamp: String(localized: "Stamp")
        case .link: String(localized: "Link")
        }
    }

    var symbol: String {
        switch self {
        case .highlight: "highlighter"
        case .underline: "underline"
        case .strikethrough: "strikethrough"
        case .pen: "pencil.tip"
        case .eraser: if #available(iOS 16, *) { "eraser" } else { "pencil.slash" }
        case .text: "character.textbox"
        case .shapes: "square.on.circle"
        case .note: "note.text"
        case .stamp: "seal"
        case .link: "link"
        }
    }

    var key: String? {
        switch self {
        case .highlight: "h"
        case .underline: "u"
        case .strikethrough: "s"
        case .pen: "p"
        case .eraser: "e"
        case .text: "t"
        case .note: "n"
        case .shapes, .stamp, .link: nil
        }
    }
}

enum AnnotationsGroup: CaseIterable {
    case markup, draw, note

    var tools: [AnnotationsTool] {
        switch self {
        case .markup: [.highlight, .underline, .strikethrough]
        case .draw: [.pen, .eraser, .text, .shapes]
        case .note: [.note, .stamp, .link]
        }
    }
}

enum ShapeKind: String, CaseIterable {
    case rect, ellipse, polyline, polygon, line, arrow, doubleArrow
    case akRoundedRect, akSpeechBubble, akStar, akPolygon

    var title: String {
        switch self {
        case .rect: String(localized: "Rectangle")
        case .ellipse: String(localized: "Oval")
        case .polyline: String(localized: "Polyline")
        case .polygon: String(localized: "Customizable Polygon")
        case .line: String(localized: "Line")
        case .arrow: String(localized: "Arrow")
        case .doubleArrow: String(localized: "Double Arrow")
        case .akRoundedRect: String(localized: "Rounded Rectangle")
        case .akSpeechBubble: String(localized: "Speech Bubble")
        case .akStar: String(localized: "Star")
        case .akPolygon: String(localized: "Polygon")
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
        case .akRoundedRect: "app"
        case .akSpeechBubble: "bubble.left"
        case .akStar: "star"
        case .akPolygon: "hexagon"
        }
    }

    var key: String? {
        switch self {
        case .rect: "r"
        case .ellipse: "o"
        case .line: "l"
        case .arrow: "a"
        case .doubleArrow: "d"
        case .polyline, .polygon, .akRoundedRect, .akSpeechBubble, .akStar, .akPolygon: nil
        }
    }

    var params: ToolKind {
        switch self {
        case .rect, .akRoundedRect, .akSpeechBubble, .akStar, .akPolygon: .rect
        case .ellipse: .ellipse
        case .polyline: .polyline
        case .polygon: .polygon
        case .line: .line
        case .arrow, .doubleArrow: .arrow
        }
    }

    var isAK: Bool {
        [.akRoundedRect, .akSpeechBubble, .akStar, .akPolygon].contains(self)
    }

    var isStamp: Bool {
        [.akSpeechBubble, .akStar, .akPolygon].contains(self)
    }

    var isOffered: Bool {
        !isAK || AKCompat.isOn
    }

    static var plain: [Self] {
        allCases.filter { !$0.isStamp }
    }

    static var stamps: [Self] {
        allCases.filter(\.isStamp)
    }

    static var stampsTitle: String {
        String(localized: "Stamps")
    }
}

enum BorderStyle: String, Codable, CaseIterable {
    case solid, dotted, shortDashed, mediumDashed, dashDotted, cloud, akDashed

    var dash: [CGFloat] {
        switch self {
        case .solid, .cloud: []
        case .akDashed: [3]
        case .dotted: [2, 2]
        case .shortDashed: [4, 4]
        case .mediumDashed: [8, 8]
        case .dashDotted: [8, 6, 1, 6]
        }
    }

    init(dash: [CGFloat]) {
        self = Self.allCases.first { $0 != .akDashed && $0.dash == dash } ?? .solid
    }

    var title: LocalizedStringKey {
        switch self {
        case .solid: "Solid"
        case .dotted: "Dotted"
        case .shortDashed: "Short Dashed"
        case .mediumDashed: "Medium Dashed"
        case .dashDotted: "Dash Dotted"
        case .cloud: "Cloud"
        case .akDashed: "Dashed"
        }
    }
}

enum NoteIcon: String, CaseIterable {
    case comment = "Comment"
    case key = "Key"
    case note = "Note"
    case help = "Help"
    case newParagraph = "NewParagraph"
    case paragraph = "Paragraph"
    case insert = "Insert"

    var title: String {
        switch self {
        case .comment: String(localized: "Comment")
        case .key: String(localized: "Key")
        case .note: String(localized: "Note")
        case .help: String(localized: "Help")
        case .newParagraph: String(localized: "New Paragraph")
        case .paragraph: String(localized: "Paragraph")
        case .insert: String(localized: "Insert")
        }
    }

    private var _kit: PDFTextAnnotationIconType {
        switch self {
        case .comment: .comment
        case .key: .key
        case .note: .note
        case .help: .help
        case .newParagraph: .newParagraph
        case .paragraph: .paragraph
        case .insert: .insert
        }
    }

    static func drawer(_ name: String?, in rect: CGRect, color: PlatformColor) -> (CGContext) -> Void {
        let note = PDFAnnotation(bounds: rect, forType: .text, withProperties: nil)
        note.iconType = (name.flatMap(Self.init) ?? .note)._kit
        note.color = color
        return { note.draw(with: .mediaBox, in: $0) }
    }

    func swatch(_ color: RGBA) -> PlatformImage {
        .drawn(CGSize(width: 16, height: 16)) { Self.drawer(rawValue, in: $1, color: color.platform)($0) }
    }
}

extension RGBA {
    #if os(macOS)
    init(_ color: NSColor) {
        let rgb = color.usingColorSpace(.deviceRGB) ?? .black
        self.init(rgb.redComponent * 255, rgb.greenComponent * 255, rgb.blueComponent * 255, rgb.alphaComponent * 255)
    }

    var platform: NSColor {
        NSColor(deviceRed: r, green: g, blue: b, alpha: a)
    }
    #else
    init(_ color: UIColor) {
        let rgb = color.cgColor.converted(to: CGColorSpaceCreateDeviceRGB(), intent: .defaultIntent, options: nil)
        let c = rgb?.components ?? [0, 0, 0, 1]
        self.init(c[0] * 255, c[1] * 255, c[2] * 255, c[3] * 255)
    }

    var platform: UIColor {
        UIColor(red: r, green: g, blue: b, alpha: a)
    }
    #endif
}

enum ToolKind: String, CaseIterable {
    case highlight, underline, squiggly, strikethrough
    case pen, eraser, text
    case rect, ellipse, polygon, polyline, line, arrow, note, akShape
    case typewriter

    var hasColor: Bool {
        self != .eraser
    }

    var hasFill: Bool {
        [.rect, .ellipse, .polygon, .akShape, .text, .typewriter].contains(self)
    }

    var isFreeText: Bool {
        [.text, .typewriter].contains(self)
    }

    var intent: String? {
        self == .typewriter ? "FreeTextTypeWriter" : nil
    }

    var isShape: Bool {
        self == .akShape || ShapeKind.allCases.contains { $0.params == self }
    }

    var hasWidth: Bool {
        [.pen, .rect, .ellipse, .polygon, .polyline, .line, .arrow, .akShape].contains(self)
    }

    var hasOpacity: Bool {
        [.rect, .ellipse, .polygon, .polyline, .line, .akShape].contains(self)
    }

    var hasBorder: Bool {
        [.rect, .ellipse, .polygon, .polyline, .line, .arrow, .akShape].contains(self)
    }

    var hasCloud: Bool {
        [.rect, .ellipse, .polygon].contains(self)
    }

    var hasHatch: Bool {
        [.rect, .ellipse, .polygon].contains(self)
    }

    var isVertex: Bool {
        [.polygon, .polyline].contains(self)
    }

    var hasBlend: Bool {
        self != .eraser
    }

    var hasIcon: Bool {
        self == .note
    }

    var borders: [BorderStyle] {
        guard self != .akShape else { return [.solid, .akDashed] }
        return BorderStyle.allCases.filter { $0 != .akDashed && (hasCloud || $0 != .cloud) }
    }

    var defaults: ToolParams {
        switch self {
        case .highlight: ToolParams(color: .yellow, blend: .multiply)
        case .note: ToolParams(color: RGBA(252, 245, 164))
        case .eraser, .typewriter: ToolParams(color: .black)
        default: ToolParams(color: .red)
        }
    }
}

struct ToolParams: Codable, Equatable {
    var color: RGBA
    var fill = RGBA.clear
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
    var size = 20.0
    var magic = false
    var variable = true
    var hatch: Hatch?
    var blend = BlendMode.normal
    var icon = NoteIcon.note.rawValue

    static let widths: [Double] = [1, 3, 6, 9, 12, 15, 18]
    static let opacities: [Double] = [0.25, 0.5, 0.75, 1]

    var platformFont: PlatformFont {
        PlatformFont.member(of: font, size: fontSize, bold: bold, italic: italic)
            ?? PlatformFont(name: font, size: fontSize) ?? .systemFont(ofSize: fontSize)
    }

    var cloud: Double? {
        border == .cloud ? Cloud.intensity : nil
    }
}

@MainActor
final class AnnotationsSettings: ObservableObject {
    static let shared = AnnotationsSettings(defaults: .standard)
    static let prefix = "PDFEditor.annotations.tool."
    static let authorKey = "PDFEditor.annotations.author"

    let defaults: UserDefaults
    @Published private var params: [ToolKind: ToolParams] = [:]
    @Published var squiggly: Bool {
        didSet { defaults.set(squiggly, forKey: "PDFEditor.annotations.squiggly") }
    }

    @Published var typewriter: Bool {
        didSet { defaults.set(typewriter, forKey: "PDFEditor.annotations.typewriter") }
    }

    @Published var insertsDate: Bool {
        didSet { defaults.set(insertsDate, forKey: "PDFEditor.annotations.insertsDate") }
    }

    @Published var dateFormat: String {
        didSet { defaults.set(dateFormat, forKey: "PDFEditor.annotations.dateFormat") }
    }

    @Published var shape: ShapeKind {
        didSet { defaults.set(shape.rawValue, forKey: "PDFEditor.annotations.shape") }
    }

    @Published var stamp: StampPick {
        didSet { _store(stamp, key: "PDFEditor.annotations.stamp") }
    }

    @Published var customStamps: [StampStyle] {
        didSet { _store(customStamps, key: "PDFEditor.annotations.customStamps") }
    }

    @Published var hatches: [Hatch] {
        didSet { _store(hatches, key: "PDFEditor.annotations.hatches") }
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        squiggly = defaults.bool(forKey: "PDFEditor.annotations.squiggly")
        typewriter = defaults.bool(forKey: "PDFEditor.annotations.typewriter")
        insertsDate = defaults.bool(forKey: "PDFEditor.annotations.insertsDate")
        dateFormat = defaults.string(forKey: "PDFEditor.annotations.dateFormat") ?? DatePresets.formats()[0]
        shape = defaults.string(forKey: "PDFEditor.annotations.shape").flatMap(ShapeKind.init) ?? .rect
        stamp = Self._load(StampPick.self, key: "PDFEditor.annotations.stamp", from: defaults) ?? .initial
        customStamps = Self._load([StampStyle].self, key: "PDFEditor.annotations.customStamps", from: defaults) ?? []
        hatches = Self._load([Hatch].self, key: "PDFEditor.annotations.hatches", from: defaults) ?? Hatch.defaults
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
        if let name = defaults.string(forKey: Self.authorKey), !name.isEmpty { return name }
        return NSFullUserName().isEmpty ? NSUserName() : NSFullUserName()
    }

    private func _store(_ value: some Encodable, key: String) {
        defaults.set(try? JSONEncoder().encode(value), forKey: key)
    }

    private static func _load<T: Decodable>(_ type: T.Type, key: String, from defaults: UserDefaults) -> T? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }
}
