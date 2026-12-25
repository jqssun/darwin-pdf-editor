import Foundation

extension PDFValue {
    var json: JSON {
        switch self {
        case .null: .null
        case let .bool(value): .bool(value)
        case let .int(value): .integer(value)
        case let .real(value): .number(Double(PDFValue.format(value)) ?? value)
        case let .name(value): .string("/" + value)
        case let .string(data): .string(Self._isText(data) ? "u:" + (text ?? "") : Self._binary(data))
        case let .array(items): .array(items.map(\.json))
        case let .dict(entries): Self._json(entries)
        case let .ref(num, gen): .string("\(num) \(gen) R")
        case let .stream(entries, _): ["stream": ["dict": Self._json(entries)]]
        }
    }

    init(json: JSON, in store: PDFStore) throws {
        switch json {
        case .null: self = .null
        case let .bool(value): self = .bool(value)
        case let .number(value): self = PDFValue(number: value)
        case let .string(value): self = try Self._scalar(value, in: store)
        case let .array(items): self = try .array(items.map { try Self._nested($0, in: store) })
        case let .object(entries):
            if let stream = entries["stream"]?.object, let dict = stream["dict"] {
                guard case let .dict(entries) = try PDFValue(json: dict, in: store) else { throw MCPError("stream.dict must be a dictionary") }
                let data = try stream["text"]?.string.map { Data($0.utf8) } ?? stream["data"]?.string.map { text in
                    guard let data = Data(base64Encoded: text) else { throw MCPError("stream.data must be base64") }
                    return data
                } ?? Data()
                let kept = entries.filter { !["Length", "Filter", "DecodeParms"].contains($0.key) }
                self = kept["Type"]?.name == "Metadata" ? .stream(kept, data) : .flate(data, kept)
            } else {
                self = try .dict(Dictionary(uniqueKeysWithValues: entries.map { key, value in
                    guard key.hasPrefix("/") else { throw MCPError("dictionary key without a slash: \(key)") }
                    return try (String(key.dropFirst()), Self._nested(value, in: store))
                }))
            }
        }
    }

    private static func _nested(_ json: JSON, in store: PDFStore) throws -> PDFValue {
        let value = try PDFValue(json: json, in: store)
        if case .stream = value { return store.add(value) }
        return value
    }

    init(number: Double) {
        self = Int(exactly: number).map(PDFValue.int) ?? .real(number)
    }

    var plain: JSON {
        switch self {
        case let .name(value): .string(value)
        case let .string(data): .string(Self._isText(data) ? text ?? "" : Self._binary(data))
        case let .array(items): .array(items.map(\.plain))
        case let .dict(entries), let .stream(entries, _): .object(entries.mapValues(\.plain))
        case let .ref(num, _): .integer(num)
        default: json
        }
    }

    private static func _json(_ entries: [String: PDFValue]) -> JSON {
        .object(Dictionary(uniqueKeysWithValues: entries.map { ("/" + $0.key, $0.value.json) }))
    }

    private static func _scalar(_ text: String, in store: PDFStore) throws -> PDFValue {
        if text.hasPrefix("/") { return .name(String(text.dropFirst())) }
        if text.hasPrefix("u:") { return .text(String(text.dropFirst(2))) }
        if text.hasPrefix("b:") {
            guard let data = Data(hex: String(text.dropFirst(2))) else { throw MCPError("not hex: \(text)") }
            return .string(data)
        }
        let parts = text.split(separator: " ")
        if parts.count == 3, parts[2] == "R", let num = Int(parts[0]) {
            guard store.object(num) != nil else { throw MCPError("object \(num) does not exist") }
            return store.ref(num)
        }
        let shown = text.count > 60 ? text.prefix(60) + "..." : text
        guard !["{", "["].contains(text.first) else {
            throw MCPError("got a string instead of an object or array: \(shown)")
        }
        throw MCPError("not qpdf JSON: \(shown) (strings start with u: or b:, names with /)")
    }

    private static func _binary(_ data: Data) -> String {
        "b:" + data.map { String(format: "%02x", $0) }.joined()
    }

    private static func _isText(_ data: Data) -> Bool {
        data.starts(with: [0xFE, 0xFF]) || data.allSatisfy { $0 >= 0x20 || $0 == 0x09 || $0 == 0x0A || $0 == 0x0D }
    }
}

extension String {
    var pdfName: String {
        hasPrefix("/") ? String(dropFirst()) : self
    }
}

private extension Data {
    init?(hex: String) {
        guard hex.allSatisfy(\.isHexDigit) else { return nil }
        let digits = Array((hex.count.isMultiple(of: 2) ? hex : hex + "0").utf8)
        self.init(stride(from: 0, to: digits.count, by: 2).compactMap { UInt8(String(decoding: digits[$0 ... $0 + 1], as: UTF8.self), radix: 16) })
    }
}
