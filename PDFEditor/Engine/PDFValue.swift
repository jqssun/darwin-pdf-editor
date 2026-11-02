import CoreGraphics
import Foundation

indirect enum PDFValue: Equatable {
    case null
    case bool(Bool)
    case int(Int)
    case real(Double)
    case string(Data)
    case name(String)
    case array([PDFValue])
    case dict([String: PDFValue])
    case ref(Int, Int)
    case stream([String: PDFValue], Data)

    var number: Double? {
        switch self {
        case let .int(value): Double(value)
        case let .real(value): value
        default: nil
        }
    }

    var int: Int? {
        switch self {
        case let .int(value): value
        case let .real(value): Int(value)
        default: nil
        }
    }

    var name: String? {
        if case let .name(value) = self { value } else { nil }
    }

    var data: Data? {
        if case let .string(value) = self { value } else { nil }
    }

    var array: [PDFValue]? {
        if case let .array(value) = self { value } else { nil }
    }

    var dict: [String: PDFValue]? {
        switch self {
        case let .dict(value), let .stream(value, _): value
        default: nil
        }
    }

    var numbers: [Double]? {
        array?.compactMap(\.number)
    }

    var ref: Int? {
        if case let .ref(num, _) = self { num } else { nil }
    }

    var rect: CGRect? {
        numbers.flatMap(CGRect.init(pdf:))
    }

    var matrix: CGAffineTransform? {
        numbers.flatMap(CGAffineTransform.init(pdf:))
    }

    static func flate(_ data: Data, _ entries: [String: PDFValue] = [:]) -> PDFValue {
        .stream(entries.merging(["Filter": .name("FlateDecode")]) { $1 }, PDFFileReader.deflate(data))
    }

    subscript(key: String) -> PDFValue? {
        dict?[key]
    }

    var text: String? {
        guard let data else { return nil }
        if data.starts(with: [0xFE, 0xFF]) {
            return String(data: data.dropFirst(2), encoding: .utf16BigEndian)
        }
        return String(data: data, encoding: .isoLatin1)
    }
}

extension PDFValue {
    var serialized: Data {
        var out = Data()
        write(to: &out)
        return out
    }

    func write(to out: inout Data) {
        switch self {
        case .null: out.append(contentsOf: Array("null".utf8))
        case let .bool(value): out.append(contentsOf: Array((value ? "true" : "false").utf8))
        case let .int(value): out.append(contentsOf: Array(String(value).utf8))
        case let .real(value): out.append(contentsOf: Array(Self.format(value).utf8))
        case let .string(value): Self._writeString(value, to: &out)
        case let .name(value): Self._writeName(value, to: &out)
        case let .array(items):
            out.append(UInt8(ascii: "["))
            for (index, item) in items.enumerated() {
                if index > 0 { out.append(UInt8(ascii: " ")) }
                item.write(to: &out)
            }
            out.append(UInt8(ascii: "]"))
        case let .dict(entries):
            Self._writeDict(entries, to: &out)
        case let .ref(num, gen): out.append(contentsOf: Array("\(num) \(gen) R".utf8))
        case let .stream(entries, data):
            var dict = entries
            dict["Length"] = .int(data.count)
            Self._writeDict(dict, to: &out)
            out.append(contentsOf: Array("\nstream\n".utf8))
            out.append(data)
            out.append(contentsOf: Array("\nendstream".utf8))
        }
    }

    static func format(_ value: Double) -> String {
        if value == value.rounded(), abs(value) < 1e9 { return String(Int(value)) }
        var text = String(format: "%.4f", value)
        while text.hasSuffix("0") {
            text.removeLast()
        }
        if text.hasSuffix(".") { text.removeLast() }
        return text == "-0" ? "0" : text
    }

    private static func _writeDict(_ entries: [String: PDFValue], to out: inout Data) {
        out.append(contentsOf: Array("<<".utf8))
        for key in entries.keys.sorted() {
            _writeName(key, to: &out)
            out.append(UInt8(ascii: " "))
            entries[key]!.write(to: &out)
            out.append(UInt8(ascii: " "))
        }
        out.append(contentsOf: Array(">>".utf8))
    }

    private static func _writeName(_ name: String, to out: inout Data) {
        out.append(UInt8(ascii: "/"))
        for scalar in name.unicodeScalars {
            let byte = UInt8(truncatingIfNeeded: scalar.value)
            if byte <= 0x20 || byte >= 0x7F || PDFLexer.isDelimiter(byte) || byte == UInt8(ascii: "#") {
                out.append(contentsOf: Array(String(format: "#%02X", byte).utf8))
            } else {
                out.append(byte)
            }
        }
    }

    private static func _writeString(_ data: Data, to out: inout Data) {
        out.append(UInt8(ascii: "<"))
        for byte in data {
            out.append(contentsOf: Array(String(format: "%02X", byte).utf8))
        }
        out.append(UInt8(ascii: ">"))
    }
}

extension CGRect {
    init?(pdf box: [Double]) {
        guard box.count == 4 else { return nil }
        self.init(x: min(box[0], box[2]), y: min(box[1], box[3]), width: abs(box[2] - box[0]), height: abs(box[3] - box[1]))
    }
}

extension CGAffineTransform {
    init?(pdf numbers: [Double]) {
        guard numbers.count == 6 else { return nil }
        self.init(a: numbers[0], b: numbers[1], c: numbers[2], d: numbers[3], tx: numbers[4], ty: numbers[5])
    }
}
