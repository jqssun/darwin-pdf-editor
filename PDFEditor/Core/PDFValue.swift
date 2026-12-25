import CoreGraphics
import Foundation
import stdio_h
import xlocale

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
        case let .real(value): value.isFinite && abs(value) < 1e15 ? Int(value) : nil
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
        .stream(entries.merging(["Filter": .name("FlateDecode")]) { $1 }, PDFFilter.deflate(data))
    }

    subscript(key: String) -> PDFValue? {
        dict?[key]
    }

    var text: String? {
        guard let data else { return nil }
        if data.starts(with: [0xFE, 0xFF]) {
            let bytes = Array(data.dropFirst(2))
            let units = stride(from: 0, to: bytes.count - 1, by: 2).map { UInt16(bytes[$0]) << 8 | UInt16(bytes[$0 + 1]) }
            return String(decoding: units, as: UTF16.self)
        }
        if data.starts(with: [0xEF, 0xBB, 0xBF]) { return String(decoding: data.dropFirst(3), as: UTF8.self) }
        return PDFDocEncoding.decode(data)
    }

    static func text(_ string: String) -> PDFValue {
        if let plain = PDFDocEncoding.encode(string), !plain.starts(with: [0xFE, 0xFF]), !plain.starts(with: [0xEF, 0xBB, 0xBF]) {
            return .string(plain)
        }
        var out = Data([0xFE, 0xFF])
        for unit in string.utf16 {
            out.append(contentsOf: [UInt8(unit >> 8), UInt8(unit & 0xFF)])
        }
        return .string(out)
    }

    static func rect(_ rect: CGRect) -> PDFValue {
        .array([rect.minX, rect.minY, rect.maxX, rect.maxY].map { .real($0) })
    }

    static func numbers(_ values: [CGFloat]) -> PDFValue {
        .array(values.map { .real($0) })
    }

    static func matrix(_ m: CGAffineTransform) -> PDFValue {
        numbers([m.a, m.b, m.c, m.d, m.tx, m.ty])
    }
}

enum PDFDocEncoding {
    private static let special: [UInt8: UInt32] = [
        0x18: 0x02D8, 0x19: 0x02C7, 0x1A: 0x02C6, 0x1B: 0x02D9, 0x1C: 0x02DD, 0x1D: 0x02DB, 0x1E: 0x02DA, 0x1F: 0x02DC,
        0x80: 0x2022, 0x81: 0x2020, 0x82: 0x2021, 0x83: 0x2026, 0x84: 0x2014, 0x85: 0x2013, 0x86: 0x0192, 0x87: 0x2044,
        0x88: 0x2039, 0x89: 0x203A, 0x8A: 0x2212, 0x8B: 0x2030, 0x8C: 0x201E, 0x8D: 0x201C, 0x8E: 0x201D, 0x8F: 0x2018,
        0x90: 0x2019, 0x91: 0x201A, 0x92: 0x2122, 0x93: 0xFB01, 0x94: 0xFB02, 0x95: 0x0141, 0x96: 0x0152, 0x97: 0x0160,
        0x98: 0x0178, 0x99: 0x017D, 0x9A: 0x0131, 0x9B: 0x0142, 0x9C: 0x0153, 0x9D: 0x0161, 0x9E: 0x017E, 0xA0: 0x20AC
    ]
    private static let undefined: Set<UInt8> = [0x7F, 0x9F, 0xAD]
    private static let reverse = Dictionary(uniqueKeysWithValues: special.map { ($1, $0) })

    static func decode(_ data: Data) -> String {
        if data.allSatisfy({ $0 < 0x18 || (0x20 ..< 0x7F).contains($0) }) { return String(decoding: data, as: UTF8.self) }
        var out = String.UnicodeScalarView()
        for byte in data {
            if let scalar = special[byte].flatMap(Unicode.Scalar.init) {
                out.append(scalar)
            } else if !undefined.contains(byte) {
                out.append(Unicode.Scalar(byte))
            }
        }
        return String(out)
    }

    static func encode(_ string: String) -> Data? {
        if string.utf8.allSatisfy({ (0x20 ..< 0x7F).contains($0) || $0 == 0x09 || $0 == 0x0A || $0 == 0x0D }) { return Data(string.utf8) }
        var out = Data()
        for scalar in string.unicodeScalars {
            if let byte = reverse[scalar.value] {
                out.append(byte)
            } else if scalar.value < 256, special[UInt8(scalar.value)] == nil, !undefined.contains(UInt8(scalar.value)),
                      scalar.value >= 0x20 || [0x09, 0x0A, 0x0D].contains(scalar.value)
            {
                out.append(UInt8(scalar.value))
            } else {
                return nil
            }
        }
        return out
    }
}

enum PDFDate {
    static func string(from date: Date) -> String {
        "D:" + formatter.string(from: date) + "Z"
    }

    static func value(_ date: Date) -> PDFValue {
        .text(string(from: date))
    }

    static func date(from text: String) -> Date? {
        let body = text.hasPrefix("D:") ? text.dropFirst(2) : Substring(text)
        let digits = body.prefix { $0.isNumber }
        guard digits.count >= 4 else { return nil }
        let padded = String(digits.prefix(14)) + String("0101000000".suffix(14 - min(digits.count, 14)))
        guard var date = formatter.date(from: padded) else { return nil }
        let zone = body.dropFirst(digits.count)
        if let sign = zone.first, sign == "+" || sign == "-" {
            let digits = zone.dropFirst().filter(\.isNumber)
            let offset = ((Int(digits.prefix(2)) ?? 0) * 60 + (Int(digits.dropFirst(2).prefix(2)) ?? 0)) * 60
            date.addTimeInterval(TimeInterval(sign == "+" ? -offset : offset))
        }
        return date
    }

    static func iso(_ date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }

    static let formatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMddHHmmss"
        return formatter
    }()
}

extension PDFValue {
    func refs(into queue: inout [Int]) {
        switch self {
        case let .ref(num, _): queue.append(num)
        case let .array(items): items.forEach { $0.refs(into: &queue) }
        case let .dict(entries), let .stream(entries, _): entries.values.forEach { $0.refs(into: &queue) }
        default: break
        }
    }

    var serialized: Data {
        var out = Data()
        write(to: &out)
        return out
    }

    func write(to out: inout Data) {
        switch self {
        case .null: out.append(contentsOf: "null".utf8)
        case let .bool(value): out.append(contentsOf: (value ? "true" : "false").utf8)
        case let .int(value): out.append(contentsOf: String(value).utf8)
        case let .real(value): out.append(Self._formatted(value))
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
        case let .ref(num, gen): out.append(contentsOf: "\(num) \(gen) R".utf8)
        case let .stream(entries, data):
            var dict = entries
            dict["Length"] = .int(data.count)
            Self._writeDict(dict, to: &out)
            out.append(contentsOf: "\nstream\n".utf8)
            out.append(data)
            out.append(contentsOf: "\nendstream".utf8)
        }
    }

    static func format(_ value: Double) -> String {
        String(decoding: _formatted(value), as: UTF8.self)
    }

    private static func _formatted(_ value: Double) -> Data {
        guard value.isFinite else { return Data("0".utf8) }
        if value == value.rounded(), abs(value) < 1e9 { return Data(String(Int(value)).utf8) }
        let places = min(10, max(4, 5 - Int(floor(log10(abs(value))))))
        var text = Data(format: _fixed[places], value)
        while text.last == UInt8(ascii: "0") {
            text.removeLast()
        }
        if text.last == UInt8(ascii: ".") { text.removeLast() }
        return text.elementsEqual("-0".utf8) ? Data("0".utf8) : text
    }

    private static func _writeDict(_ entries: [String: PDFValue], to out: inout Data) {
        out.append(contentsOf: "<<".utf8)
        for (key, value) in entries.sorted(by: { $0.key < $1.key }) {
            _writeName(key, to: &out)
            out.append(UInt8(ascii: " "))
            value.write(to: &out)
            out.append(UInt8(ascii: " "))
        }
        out.append(contentsOf: ">>".utf8)
    }

    private static func _writeName(_ name: String, to out: inout Data) {
        out.append(UInt8(ascii: "/"))
        if name.utf8.allSatisfy(_isPlain) { return out.append(contentsOf: name.utf8) }
        let bytes = name.unicodeScalars.allSatisfy { $0.value <= 0xFF } ? name.unicodeScalars.map { UInt8($0.value) } : Array(name.utf8)
        for byte in bytes where byte != 0 {
            if _isPlain(byte) {
                out.append(byte)
            } else {
                out.append(contentsOf: [UInt8(ascii: "#"), _digits[Int(byte >> 4)], _digits[Int(byte & 0x0F)]])
            }
        }
    }

    private static func _isPlain(_ byte: UInt8) -> Bool {
        byte > 0x20 && byte < 0x7F && !PDFLexer.isDelimiter(byte) && byte != UInt8(ascii: "#")
    }

    private static let _digits = Array("0123456789ABCDEF".utf8)
    private static let _fixed = (0 ... 10).map { "%.\($0)f" }

    private static func _writeString(_ data: Data, to out: inout Data) {
        out.append(UInt8(ascii: "<"))
        var hex = [UInt8](repeating: 0, count: data.count * 2)
        for (index, byte) in data.enumerated() {
            hex[index * 2] = _digits[Int(byte >> 4)]
            hex[index * 2 + 1] = _digits[Int(byte & 0x0F)]
        }
        out.append(contentsOf: hex)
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
    var operands: String {
        [a, b, c, d, tx, ty].map { PDFValue.format($0) }.joined(separator: " ")
    }

    init?(pdf numbers: [Double]) {
        guard numbers.count == 6 else { return nil }
        self.init(a: numbers[0], b: numbers[1], c: numbers[2], d: numbers[3], tx: numbers[4], ty: numbers[5])
    }
}

extension Data {
    init(format: String, _ arguments: CVarArg...) {
        self = withUnsafeTemporaryAllocation(of: CChar.self, capacity: 512) { buffer in
            let count = Int(withVaList(arguments) { vsnprintf_l(buffer.baseAddress, buffer.count, nil, format, $0) })
            if count < buffer.count { return Data(UnsafeRawBufferPointer(start: buffer.baseAddress, count: Swift.max(count, 0))) }
            var large = [CChar](repeating: 0, count: count + 1)
            _ = withVaList(arguments) { vsnprintf_l(&large, large.count, nil, format, $0) }
            return large.withUnsafeBytes { Data($0.prefix(count)) }
        }
    }
}

extension String {
    var nameBytes: String {
        String(decoding: utf8.map { UInt16($0) }, as: UTF16.self)
    }

    var nameText: String {
        guard unicodeScalars.allSatisfy({ $0.value <= 0xFF }) else { return self }
        return String(bytes: unicodeScalars.map { UInt8($0.value) }, encoding: .utf8) ?? self
    }
}
