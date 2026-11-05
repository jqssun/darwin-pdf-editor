import CoreGraphics
import Foundation

struct AKAnnotation: Equatable {
    enum Field: Equatable {
        case bool(Bool)
        case int(Int)
        case real(Double)
        case text(String)
        case data(Data)
        case rect(CGRect)
        case point(CGPoint)
        case date(Date)
        case object(NSObject)
    }

    enum Kind: String {
        case rect = "AKRectAnnotation"
        case oval = "AKOvalAnnotation"
        case textBox = "AKTextBoxAnnotation"
        case arrow = "AKArrowAnnotation"
        case doodle = "AKDoodleAnnotation"
        case image = "AKImageAnnotation"
        case star = "AKStarAnnotation"
        case polygon = "AKPolygonAnnotation"
        case heart = "AKHeartAnnotation"
        case triangle = "AKTriangleAnnotation"
        case speech = "AKSpeechBubbleAnnotation"
        case thought = "AKThoughtBubbleAnnotation"

        var rotates: Bool {
            self != .arrow
        }

        var isShape: Bool {
            [.star, .polygon, .heart, .triangle, .speech, .thought].contains(self)
        }

        var isBubble: Bool {
            self == .speech || self == .thought
        }

        var holdsText: Bool {
            ![.textBox, .doodle, .image].contains(self)
        }

        var fixesText: Bool {
            holdsText && self != .arrow
        }

        var fills: Bool {
            ![.arrow, .doodle, .image].contains(self)
        }

        func pads(width: CGFloat) -> (pre: CGFloat, post: CGFloat) {
            switch self {
            case .rect, .oval, .textBox: (width / 2, 1)
            case .doodle: (width, 1)
            case .image, .arrow: (0, 1)
            case .star, .polygon, .heart, .triangle, .speech, .thought: (4 * width, 1)
            }
        }

        func border(width: CGFloat) -> CGFloat {
            isShape ? 0 : pads(width: width).pre
        }
    }

    fileprivate enum Shape {
        case bool, int, real, text, data, rect, point, date
    }

    fileprivate static let schema: [String: Shape] = [
        "akVers": .int, "akPlat": .int, "UUID": .text, "author": .text, "modificationDate": .date,
        "editsDisableAppearanceOverride": .bool, "rotationAngle": .real, "originalExifOrientation": .int,
        "originalModelBaseScaleFactor": .real, "textIsClipped": .bool, "textIsFixedWidth": .bool, "textIsFixedHeight": .bool,
        "shouldUsePlaceholderText": .bool, "customPlaceholderText": .text, "formContentType": .int, "AKIsFormFieldKey": .bool,
        "appearanceOverridePDF": .data, "rectangle": .rect, "strokeWidth": .real, "dashed": .bool, "hasShadow": .bool,
        "brushStyle": .int, "strokeColorString": .text, "fillColorString": .text, "annotationTextRTF": .data,
        "typingAttributesRTF": .data, "cornerRadius": .real, "startPoint": .point, "endPoint": .point, "midPoint": .point,
        "arrowHeadStyle": .int, "path": .data, "pathIsPrestroked": .bool, "pathIsDot": .bool, "imageAsData": .data,
        "horizontallyFlipped": .bool, "verticallyFlipped": .bool, "pointCount": .int, "innerRadiusFactor": .real,
        "pointyBitPoint": .point, "pointyBitBaseWidthAngle": .real, "foregroundColorSDR": .text
    ]

    var name: String
    var fields: [String: Field]

    #if os(macOS)
    private static let _platform = 1
    #else
    private static let _platform = 2
    #endif

    init(_ kind: Kind) {
        name = kind.rawValue
        fields = [
            "akVers": .int(2), "akPlat": .int(Self._platform), "UUID": .text(UUID().uuidString), "AKIsFormFieldKey": .bool(false),
            "editsDisableAppearanceOverride": .bool(true), "formContentType": .int(0), "hasShadow": .bool(false),
            "originalExifOrientation": .int(0), "originalModelBaseScaleFactor": .real(1), "shouldUsePlaceholderText": .bool(true),
            "textIsClipped": .bool(false), "textIsFixedWidth": .bool(kind.fixesText), "textIsFixedHeight": .bool(kind.fixesText)
        ]
        if kind.rotates { fields["rotationAngle"] = .real(0) }
        if kind != .image { fields.merge(["brushStyle": .int(0), "dashed": .bool(false), "strokeWidth": .real(0)]) { $1 } }
        switch kind {
        case .rect: fields["cornerRadius"] = .real(0)
        case .doodle: fields.merge(["pathIsDot": .bool(false), "pathIsPrestroked": .bool(false)]) { $1 }
        case .image, .triangle: fields.merge(["horizontallyFlipped": .bool(false), "verticallyFlipped": .bool(false)]) { $1 }
        case .heart: fields["verticallyFlipped"] = .bool(false)
        case .polygon: fields.merge(["pointCount": .int(6), "verticallyFlipped": .bool(false)]) { $1 }
        case .star: fields.merge(["pointCount": .int(5), "innerRadiusFactor": .real(0.381966), "verticallyFlipped": .bool(false)]) { $1 }
        case .speech: fields["pointyBitBaseWidthAngle"] = .real(25)
        default: break
        }
    }

    init?(blob: Data) {
        guard let plist = try? PropertyListSerialization.propertyList(from: blob, format: nil) as? [String: Any],
              let objects = plist["$objects"] as? [Any],
              let name = objects.lazy.compactMap({ $0 as? [String: Any] })
              .first(where: { ($0["$classes"] as? [String])?.contains("AKAnnotation") == true })?["$classname"] as? String,
              let reader = try? NSKeyedUnarchiver(forReadingFrom: blob) else { return nil }
        reader.setClass(_Coded.self, forClassName: name)
        guard let root = reader.decodeObject(of: _Coded.self, forKey: NSKeyedArchiveRootObjectKey) else { return nil }
        self.name = name
        fields = root.fields
    }

    var blob: Data {
        let writer = NSKeyedArchiver(requiringSecureCoding: true)
        writer.setClassName(name, for: _Coded.self)
        writer.encode(_Coded(fields), forKey: NSKeyedArchiveRootObjectKey)
        writer.finishEncoding()
        return writer.encodedData
    }

    var kind: Kind? {
        Kind(rawValue: name)
    }

    subscript(key: String) -> Field? {
        get { fields[key] }
        set { fields[key] = newValue }
    }

    var rectangle: CGRect {
        get { if case let .rect(rect)? = fields["rectangle"] { rect } else { .null } }
        set { fields["rectangle"] = .rect(newValue) }
    }

    var angle: CGFloat {
        get { if case let .real(value)? = fields["rotationAngle"] { value } else { 0 } }
        set { fields["rotationAngle"] = .real(newValue) }
    }

    var strokeWidth: CGFloat {
        real("strokeWidth")
    }

    func real(_ key: String) -> CGFloat {
        switch fields[key] {
        case let .real(value)?: value
        case let .int(value)?: CGFloat(value)
        default: 0
        }
    }

    func int(_ key: String) -> Int {
        switch fields[key] {
        case let .int(value)?: value
        case let .real(value)?: Int(value)
        default: 0
        }
    }

    func flag(_ key: String) -> Bool {
        if case let .bool(value)? = fields[key] { value } else { false }
    }

    func point(_ key: String) -> CGPoint? {
        if case let .point(value)? = fields[key] { value } else { nil }
    }

    func color(_ key: String) -> RGBA? {
        guard case let .text(text)? = fields[key] else { return nil }
        let parts = text.split(separator: " ")
        let values = parts.compactMap { Double($0) }
        switch parts.count {
        case 6 where values.count >= 4: return RGBA(values[0] * 255, values[1] * 255, values[2] * 255, values[3] * 255)
        case 4 where values.count >= 2: return RGBA(values[0] * 255, values[0] * 255, values[0] * 255, values[1] * 255)
        default: return nil
        }
    }

    mutating func setColor(_ key: String, _ color: RGBA?) {
        fields[key] = color.map {
            .text(String(format: "%f %f %f %f kCGColorSpaceSRGB %f", $0.r, $0.g, $0.b, $0.a, 1.0))
        }
    }
}

@objc(PDFEAKCoded)
private final class _Coded: NSObject, NSSecureCoding {
    static var supportsSecureCoding: Bool {
        true
    }

    let fields: [String: AKAnnotation.Field]

    init(_ fields: [String: AKAnnotation.Field]) {
        self.fields = fields
    }

    required init?(coder: NSCoder) {
        var fields: [String: AKAnnotation.Field] = [:]
        for (key, shape) in AKAnnotation.schema where coder.containsValue(forKey: key) {
            let plain: [AnyClass] = [NSDictionary.self, NSString.self, NSNumber.self]
            fields[key] = switch shape {
            case .bool: .bool(coder.decodeBool(forKey: key))
            case .int: .int(coder.decodeInteger(forKey: key))
            case .real: .real(coder.decodeDouble(forKey: key))
            case .text: coder.decodeObject(of: NSString.self, forKey: key).map { .text($0 as String) }
            case .data: coder.decodeObject(of: NSData.self, forKey: key).map { .data($0 as Data) }
            case .date: coder.decodeObject(of: NSDate.self, forKey: key).map { .date($0 as Date) }
            case .rect: (coder.decodeObject(of: plain, forKey: key) as? NSDictionary)
                .flatMap { CGRect(dictionaryRepresentation: $0 as CFDictionary) }.map { .rect($0) }
            case .point: (coder.decodeObject(of: plain, forKey: key) as? NSDictionary)
                .flatMap { CGPoint(dictionaryRepresentation: $0 as CFDictionary) }.map { .point($0) }
            }
        }
        self.fields = fields
    }

    func encode(with coder: NSCoder) {
        for (key, field) in fields {
            switch field {
            case let .bool(value): coder.encode(value, forKey: key)
            case let .int(value): coder.encode(value, forKey: key)
            case let .real(value): coder.encode(value, forKey: key)
            case let .text(value): coder.encode(value as NSString, forKey: key)
            case let .data(value): coder.encode(value as NSData, forKey: key)
            case let .date(value): coder.encode(value as NSDate, forKey: key)
            case let .rect(value): coder.encode(value.dictionaryRepresentation as NSDictionary, forKey: key)
            case let .point(value): coder.encode(value.dictionaryRepresentation as NSDictionary, forKey: key)
            case let .object(value): coder.encode(value, forKey: key)
            }
        }
    }
}
