import Foundation

struct MCPFlags: Sendable {
    let names: [(bit: Int, name: String)]

    static let annot = MCPFlags(names: [
        (1, "Invisible"), (2, "Hidden"), (3, "Print"), (4, "NoZoom"), (5, "NoRotate"),
        (6, "NoView"), (7, "ReadOnly"), (8, "Locked"), (9, "ToggleNoView"), (10, "LockedContents")
    ])

    static let field = MCPFlags(names: [
        (1, "ReadOnly"), (2, "Required"), (3, "NoExport"), (13, "Multiline"), (14, "Password"), (15, "NoToggleToOff"),
        (16, "Radio"), (17, "Pushbutton"), (18, "Combo"), (19, "Edit"), (20, "Sort"), (21, "FileSelect"), (22, "MultiSelect"),
        (23, "DoNotSpellCheck"), (24, "DoNotScroll"), (25, "Comb"), (26, "RichText"), (26, "RadiosInUnison"), (27, "CommitOnSelChange")
    ])

    func only(_ bits: Int, except name: String) -> MCPFlags {
        MCPFlags(names: names.filter { bits & 1 << ($0.bit - 1) != 0 && $0.name != name })
    }

    var list: String {
        names.map(\.name).joined(separator: ", ")
    }

    func value(_ json: JSON, current: Int = 0) -> Int? {
        if let raw = json.int { return raw }
        if let changes = json.object {
            var raw = current
            for (name, on) in changes {
                guard let bit = _bit(name), let on = on.bool else { return nil }
                raw = on ? raw | 1 << (bit - 1) : raw & ~(1 << (bit - 1))
            }
            return raw
        }
        guard let items = json.array else { return nil }
        var raw = 0
        for item in items {
            guard let bit = item.int ?? item.string.flatMap(_bit) else { return nil }
            raw |= 1 << (bit - 1)
        }
        return raw
    }

    private func _bit(_ name: String) -> Int? {
        names.first { $0.name == name }?.bit
    }

    var schema: JSON {
        ["type": ["integer", "array", "object"]]
    }
}

struct MCPKey: Sendable {
    enum Kind: Sendable {
        case text
        case texts
        case name([String])
        case names([String], Int?)
        case number
        case integer
        case boolean
        case numbers(Int?)
        case color
        case rect
        case dict([MCPKey])
        case flags(MCPFlags)
        case ref
        case date
        case value
        case script
        case paths
    }

    let name: String
    let kind: Kind
    let description: String

    init(_ name: String, _ kind: Kind, _ description: String) {
        self.name = name
        self.kind = kind
        self.description = description
    }

    private static func _date(_ text: String) -> Date? {
        if text.hasPrefix("D:") { return PDFDate.date(from: text) }
        let iso = ISO8601DateFormatter()
        if let date = iso.date(from: text) { return date }
        iso.formatOptions = [.withFullDate]
        return iso.date(from: text)
    }

    var schema: JSON {
        let base = _schema
        guard let type = base["type"] else { return base }
        var nullable = base.merging(["type": .array((type.array ?? [type]) + ["null"])])
        if let values = base["enum"]?.array { nullable = nullable.merging(["enum": .array(values + [.null])]) }
        return nullable
    }

    private var _schema: JSON {
        let about = description
        switch kind {
        case .text, .date: return MCPSchema.string(about)
        case .texts: return MCPSchema.array(["type": "string"], about)
        case let .name(values): return MCPSchema.string(about, oneOf: values)
        case let .names(values, count): return MCPSchema.array(["type": "string", "enum": .array(values.map(JSON.string))], about, count: count)
        case .number: return MCPSchema.number(about)
        case .integer: return MCPSchema.integer(about)
        case .boolean: return MCPSchema.boolean(about)
        case let .numbers(count): return MCPSchema.array(["type": "number"], about, count: count)
        case .color: return MCPSchema.color(about)
        case .rect: return MCPSchema.array(["type": "number"], about, count: 4)
        case .value: return MCPSchema.any(about)
        case .paths: return MCPSchema.array(["type": "array", "items": ["type": "number"]], about)
        case .script: return MCPSchema.any(about)
        case let .dict(keys): return MCPSchema.described(["type": "object", "properties": .object(keys.properties), "additionalProperties": false], about)
        case let .flags(flags): return MCPSchema.described(flags.schema, about)
        case .ref: return MCPSchema.integer(about)
        }
    }

    func value(_ json: JSON, in store: PDFStore) throws -> PDFValue? {
        if json.isNull { return nil }
        let wrong = MCPError("\(name) must be \(_expected)")
        switch kind {
        case .text:
            guard let text = json.string else { throw wrong }
            return .text(text)
        case let .name(values):
            guard let text = json.string.map(\.pdfName), values.isEmpty || values.contains(text) else { throw wrong }
            return .name(text)
        case let .names(values, count):
            let names = json.array?.compactMap { $0.string?.pdfName } ?? []
            guard names.count == json.array?.count, count.map({ $0 == names.count }) ?? true, names.allSatisfy(values.contains) else { throw wrong }
            return .array(names.map(PDFValue.name))
        case .number:
            guard let number = json.number else { throw wrong }
            return PDFValue(number: number)
        case .integer:
            guard let number = json.int else { throw wrong }
            return .int(number)
        case .boolean:
            guard let flag = json.bool else { throw wrong }
            return .bool(flag)
        case let .numbers(count):
            guard let numbers = json.numbers, count.map({ $0 == numbers.count }) ?? true else { throw wrong }
            return .array(numbers.map(PDFValue.init(number:)))
        case .color:
            guard try MCPInput(values: [name: json]).color(name) != nil, let numbers = json.numbers else { throw wrong }
            return .array(numbers.map(PDFValue.real))
        case .rect:
            guard let rect = json.numbers.flatMap(CGRect.init(pdf:)) else { throw wrong }
            return .rect(rect)
        case .date:
            guard let text = json.string, let date = Self._date(text) else { throw wrong }
            return PDFDate.value(date)
        case .texts:
            guard let strings = json.array?.compactMap(\.string), strings.count == json.array?.count else { throw wrong }
            return .array(strings.map(PDFValue.text))
        case .value:
            return try PDFValue(json: json, in: store)
        case .script:
            return try json.string.map(MCPScripts.script) ?? MCPDest.action(json, in: store, key: name)
        case .paths:
            guard let paths = json.array?.compactMap(\.numbers), paths.count == json.array?.count else { throw wrong }
            return .array(paths.map { .array($0.map(PDFValue.real)) })
        case let .flags(flags):
            guard let raw = flags.value(json) else { throw wrong }
            return .int(raw)
        case .ref:
            guard let num = json.int, store.object(num) != nil else { throw wrong }
            return store.ref(num)
        case let .dict(keys):
            guard let object = json.object else { throw wrong }
            return .dict(try keys.changes(object, of: name, in: store).compactMapValues { $0 })
        }
    }

    var isDict: Bool {
        if case .dict = kind { true } else { false }
    }

    func merged(_ json: JSON, into entries: [String: PDFValue], in store: PDFStore) throws -> PDFValue? {
        guard case let .dict(keys) = kind, !json.isNull else { return try value(json, in: store) }
        guard let object = json.object else { throw MCPError("\(name) must be \(_expected)") }
        var entries = entries
        for (key, value) in try keys.changes(object, of: name, in: store) { entries[key] = value }
        return entries.isEmpty ? nil : .dict(entries)
    }

    @MainActor
    func merge(_ json: JSON, into annot: Annot) throws {
        annot[name] = try merged(json, into: annot.store.dict(annot.dict[name]), in: annot.store)
    }

    private var _expected: String {
        switch kind {
        case .text: "a string"
        case let .name(values): values.isEmpty ? "a name" : "one of " + values.joined(separator: ", ")
        case let .names(values, count): "an array of \(count.map { "\($0) " } ?? "")names from " + values.joined(separator: ", ")
        case .number: "a number"
        case .integer: "an integer"
        case .boolean: "a boolean"
        case let .numbers(count): count.map { "an array of \($0) numbers" } ?? "an array of numbers"
        case .color: "an array of 0, 1, 3 or 4 numbers between 0 and 1"
        case .rect: "an array [llx lly urx ury]"
        case .date: "an ISO 8601 date (1970-01-01 or 1970-01-01T00:00:00Z) or a PDF date (D:19700101000000Z)"
        case .value: "qpdf JSON"
        case .script: "JavaScript or an action dictionary"
        case .paths: "an array of paths, each [x1 y1 x2 y2 ...]"
        case .texts: "an array of strings"
        case let .dict(keys): "an object with keys " + keys.map(\.name).joined(separator: ", ")
        case let .flags(flags): "like {\"\(flags.names[0].name)\": true}, an array of names or an integer. Names: " + flags.names.map(\.name).joined(separator: ", ")
        case .ref: "the number of an existing object"
        }
    }
}

extension [MCPKey] {
    var properties: [String: JSON] {
        Dictionary(uniqueKeysWithValues: map { ($0.name, $0.schema) })
    }

    func check(_ object: [String: JSON], of name: String) throws {
        if let stray = object.keys.sorted().first(where: { key in !contains { $0.name == key } }) {
            throw MCPError("unknown key \(stray) in \(name) (allowed: \(map(\.name).joined(separator: ", ")))")
        }
    }

    func apply(_ input: MCPInput, to set: (String, PDFValue?) throws -> Void, in store: PDFStore) throws {
        for key in self {
            guard let json = input.values[key.name] else { continue }
            try set(key.name, key.value(json, in: store))
        }
    }

    func changes(_ object: [String: JSON], of name: String, in store: PDFStore) throws -> [String: PDFValue?] {
        try check(object, of: name)
        var out: [String: PDFValue?] = [:]
        try apply(MCPInput(values: object), to: { out[$0] = .some($1) }, in: store)
        return out
    }
}
