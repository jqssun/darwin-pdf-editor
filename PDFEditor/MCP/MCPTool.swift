import Foundation

struct MCPTool: Sendable {
    let name: String
    let description: String
    let input: JSON
    var readOnly = false
    let run: @MainActor @Sendable (MCPInput) async throws -> MCPOutput

    var listing: JSON {
        [
            "name": .string(name),
            "description": .string(description),
            "inputSchema": input,
            "annotations": ["readOnlyHint": .bool(readOnly), "destructiveHint": .bool(!readOnly)]
        ]
    }

    func call(_ arguments: [String: JSON]) async -> JSON {
        do {
            let known = input["properties"]?.object ?? [:]
            if input["additionalProperties"] == .bool(false), let unknown = arguments.keys.sorted().first(where: { known[$0] == nil }) {
                throw MCPError("unknown argument \(unknown) (allowed: \(known.keys.sorted().joined(separator: ", ")))")
            }
            return try await run(MCPInput(values: arguments)).result
        } catch {
            return ["content": [["type": "text", "text": .string(error.localizedDescription)]], "isError": true]
        }
    }

    static func named(_ name: String) -> MCPTool? {
        all.first { $0.name == name }
    }
}

extension MCPTool {
    init(name: String, description: String, input: JSON, readOnly: Bool = false, run: @escaping @MainActor @Sendable (MCPDocument, MCPInput) async throws -> MCPOutput) {
        let properties = (input["properties"]?.object ?? [:]).merging(["document": MCPSchema.document]) { $1 }
        self.init(name: name, description: description, input: input.merging(["properties": .object(properties)]), readOnly: readOnly) { input in
            try await run(MCPDocument.resolve(input), input)
        }
    }
}

extension JSON {
    func merging(_ other: [String: JSON]) -> JSON {
        .object((object ?? [:]).merging(other) { $1 })
    }
}

struct MCPError: LocalizedError {
    let errorDescription: String?

    init(_ message: String) {
        errorDescription = message
    }
}

enum MCPOutput: Sendable {
    case json(JSON)
    case image(Data, mime: String, json: JSON)

    var result: JSON {
        switch self {
        case let .json(value):
            ["content": [Self._text(value)], "isError": false]
        case let .image(data, mime, value):
            ["content": [["type": "image", "data": .string(data.base64EncodedString()), "mimeType": .string(mime)], Self._text(value)], "isError": false]
        }
    }

    private static func _text(_ value: JSON) -> JSON {
        ["type": "text", "text": .string(String(decoding: value.data, as: UTF8.self))]
    }
}

enum MCPList {
    static let limit = 40000

    static func entries<Items: Sequence>(_ key: String, _ items: Items, from start: Int = 0, _ describe: (Items.Element) throws -> JSON?) rethrows -> [String: JSON] {
        var out: [JSON] = [], size = 0
        for (index, item) in items.enumerated().dropFirst(start) {
            guard let json = try describe(item) else { continue }
            size += json.data.count
            if size > limit, !out.isEmpty { return [key: .array(out), "nextCursor": .integer(index)] }
            out.append(json)
        }
        return [key: .array(out)]
    }
}

struct MCPInput: Sendable {
    let values: [String: JSON]

    subscript(key: String) -> JSON? {
        guard let value = values[key], !value.isNull else { return nil }
        return value
    }

    func has(_ key: String) -> Bool {
        self[key] != nil
    }

    func value<T>(_ key: String, _ kind: String, _ read: (JSON) -> T?) throws -> T? {
        guard let raw = self[key] else { return nil }
        guard let value = read(raw) else { throw MCPError("\(key) must be \(kind)") }
        return value
    }

    func required<T>(_ key: String, _ kind: String, _ read: (JSON) -> T?) throws -> T {
        guard let value = try value(key, kind, read) else { throw MCPError("\(key) is missing") }
        return value
    }

    func string(_ key: String) throws -> String? {
        try value(key, "a string", \.string)
    }

    func number(_ key: String) throws -> Double? {
        try value(key, "a number", \.number)
    }

    func int(_ key: String) throws -> Int? {
        try value(key, "an integer", \.int)
    }

    func cursor() throws -> Int {
        let cursor = try int("cursor") ?? 0
        guard cursor >= 0 else { throw MCPError("cursor cannot be negative") }
        return cursor
    }

    func refuseCursor() throws {
        guard !has("cursor") else { throw MCPError("cursor only works for lists, not together with a change") }
    }

    func plain(_ needed: String = "op") throws {
        guard values.keys.allSatisfy(["document", "cursor"].contains) else { throw MCPError("\(needed) is missing") }
    }

    func quadding() throws -> Int? {
        guard let q = try int("Q") else { return nil }
        guard FreeTextLayout.quadding.indices.contains(q) else { throw MCPError("Q must be 0, 1 or 2") }
        return q
    }

    func bool(_ key: String) throws -> Bool? {
        try value(key, "a boolean", \.bool)
    }

    func numbers(_ key: String) throws -> [Double]? {
        try value(key, "an array of numbers", \.numbers)
    }

    func rect(_ key: String) throws -> CGRect? {
        try value(key, "a rectangle [llx lly urx ury]") { $0.numbers.flatMap(CGRect.init(pdf:)) }
    }

    func point(_ key: String) throws -> CGPoint? {
        try value(key, "a point [x y]") { json in json.numbers.flatMap { $0.count == 2 ? CGPoint(x: $0[0], y: $0[1]) : nil } }
    }

    func color(_ key: String) throws -> RGBA? {
        try value(key, "a color of 0, 1, 3 or 4 numbers between 0 and 1") { json in
            guard let parts = json.numbers, [0, 1, 3, 4].contains(parts.count), parts.allSatisfy((0 ... 1).contains) else { return nil }
            return parts.isEmpty ? RGBA.clear : RGBA(pdf: parts)
        }
    }

    func choice<T: RawRepresentable & CaseIterable>(_ key: String, _ type: T.Type) throws -> T? where T.RawValue == String {
        try value(key, "one of " + T.allCases.map(\.rawValue).joined(separator: ", ")) { $0.string.flatMap(T.init(rawValue:)) }
    }
}

enum MCPSchema {
    static func object(_ properties: [String: JSON], required: [String] = []) -> JSON {
        ["type": "object", "properties": .object(properties), "required": .array(required.map(JSON.string)), "additionalProperties": false]
    }

    static func described(_ schema: JSON, _ description: String) -> JSON {
        description.isEmpty ? schema : schema.merging(["description": .string(description)])
    }

    static func string(_ description: String = "", oneOf values: [String] = []) -> JSON {
        described(values.isEmpty ? ["type": "string"] : ["type": "string", "enum": .array(values.map(JSON.string))], description)
    }

    static func number(_ description: String = "") -> JSON {
        described(["type": "number"], description)
    }

    static func integer(_ description: String = "") -> JSON {
        described(["type": "integer"], description)
    }

    static func boolean(_ description: String = "") -> JSON {
        described(["type": "boolean"], description)
    }

    static func array(_ items: JSON, _ description: String = "", count: Int? = nil) -> JSON {
        var schema: [String: JSON] = ["type": "array", "items": items]
        if let count { schema["minItems"] = .integer(count); schema["maxItems"] = .integer(count) }
        return described(.object(schema), description)
    }

    static func objects(_ description: String, named: Bool = false) -> JSON {
        let kind: JSON = named ? ["type": ["integer", "string"]] : ["type": "integer"]
        return described(["anyOf": [kind, ["type": "array", "items": kind]]], description)
    }

    static func strings(_ description: String) -> JSON {
        described(["type": ["string", "array", "null"], "items": ["type": "string"]], description)
    }

    static func reference(_ description: String) -> JSON {
        described(["anyOf": [["type": "integer"], ["type": "string"], ["type": "null"]]], description)
    }

    static func color(_ description: String = "") -> JSON {
        array(["type": "number"], description)
    }

    static func any(_ description: String) -> JSON {
        described([:], description)
    }

    static let page = integer("0-based")
    static let cursor = integer("nextCursor from the last result")
    static let pages = array(["type": "integer"], "default: all")
}
