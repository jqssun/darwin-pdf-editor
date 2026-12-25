import Foundation

enum JSON: Sendable, Equatable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSON])
    case object([String: JSON])

    init(data: Data) throws {
        self = try JSONDecoder().decode(JSON.self, from: data)
    }

    var data: Data {
        (try? JSONEncoder.mcp.encode(self)) ?? Data("null".utf8)
    }

    subscript(key: String) -> JSON? {
        if case let .object(entries) = self { entries[key] } else { nil }
    }

    var string: String? {
        if case let .string(value) = self { value } else { nil }
    }

    var number: Double? {
        if case let .number(value) = self { value } else { nil }
    }

    var int: Int? {
        number.flatMap { Int(exactly: $0) }
    }

    var bool: Bool? {
        if case let .bool(value) = self { value } else { nil }
    }

    var array: [JSON]? {
        if case let .array(items) = self { items } else { nil }
    }

    var numbers: [Double]? {
        array.flatMap { items in
            let numbers = items.compactMap(\.number)
            return numbers.count == items.count ? numbers : nil
        }
    }

    static func integer(_ value: Int) -> JSON {
        .number(Double(value))
    }

    var strings: [String]? {
        array.flatMap { items in
            let strings = items.compactMap(\.string)
            return strings.count == items.count ? strings : nil
        }
    }

    var ints: [Int]? {
        array.flatMap { items in
            let ints = items.compactMap(\.int)
            return ints.count == items.count ? ints : nil
        }
    }

    var object: [String: JSON]? {
        if case let .object(entries) = self { entries } else { nil }
    }

    var isNull: Bool {
        self == .null
    }
}

extension JSON: Codable {
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSON].self) {
            self = .array(value)
        } else {
            self = try .object(container.decode([String: JSON].self))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case let .bool(value): try container.encode(value)
        case let .number(value):
            if let whole = Int64(exactly: value) { try container.encode(whole) } else { try container.encode(value) }
        case let .string(value): try container.encode(value)
        case let .array(value): try container.encode(value)
        case let .object(value): try container.encode(value)
        }
    }
}

extension JSON: ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByFloatLiteral,
    ExpressibleByBooleanLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral, ExpressibleByNilLiteral {
    init(stringLiteral value: String) {
        self = .string(value)
    }

    init(integerLiteral value: Int) {
        self = .number(Double(value))
    }

    init(floatLiteral value: Double) {
        self = .number(value)
    }

    init(booleanLiteral value: Bool) {
        self = .bool(value)
    }

    init(arrayLiteral elements: JSON...) {
        self = .array(elements)
    }

    init(dictionaryLiteral elements: (String, JSON)...) {
        self = .object(Dictionary(elements) { _, last in last })
    }

    init(nilLiteral: ()) {
        self = .null
    }
}

extension JSONEncoder {
    static var mcp: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }
}
