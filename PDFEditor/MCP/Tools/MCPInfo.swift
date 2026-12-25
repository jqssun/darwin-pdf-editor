import Foundation

extension MCPTool {
    static let pageLabels = MCPTool(
        name: "PageLabels",
        description: "Returns the page labels, or replaces all of them with ranges. [] removes them. A range lasts until the next one starts.",
        input: MCPSchema.object([
            "ranges": MCPSchema.array(["type": "object", "properties": .object(MCPLabels.labels.properties.merging([
                "page": MCPSchema.integer()
            ]) { $1 }), "required": ["page"], "additionalProperties": false], "[{\"page\": 0, \"S\": \"r\"}, {\"page\": 4, \"S\": \"D\"}] gives i, ii, iii, iv, 1, 2...")
        ])
    ) { document, input in
        let doc = try document.editor().doc
        guard let json = input.values["ranges"] else { return .json(MCPLabels.read(document, doc)) }
        guard let items = json.isNull ? [] : json.array else { throw MCPError("ranges must be an array of {page, S, P, St}") }
        var ranges: [Int: PageLabel] = [:]
        for item in items {
            guard let object = item.object else { throw MCPError("ranges must be an array of {page, S, P, St}") }
            try MCPLabels.labels.check(object.filter { $0.key != "page" }, of: "ranges")
            let range = MCPInput(values: object)
            let page = try doc.checked(range.required("page", "a 0-based page index", \.int))
            var entries: [String: PDFValue] = [:]
            try MCPLabels.labels.apply(range, to: { entries[$0] = $1 }, in: doc.store)
            let start = entries["St"]?.int ?? 1
            guard start >= 1 else { throw MCPError("St must be at least 1") }
            ranges[page] = PageLabel(style: entries["S"]?.name.flatMap(PageLabel.Style.init), prefix: entries["P"]?.text ?? "", start: start)
        }
        try document.perform(String(localized: "Page Labels")) { _ in doc.pageLabels = ranges }
        return .json(MCPLabels.read(document, doc))
    }

    static let info = MCPTool(
        name: "Info",
        description: """
        Document properties. Without keys you get what is there. Dates are ISO 8601 (1970-01-01, 1970-01-01T00:00:00Z) or PDF \
        dates (D:19700101000000Z), and ModDate is set automatically unless you pass it. Keys that are not listed become custom \
        properties. The listed ones also go into the XMP metadata.
        """,
        input: MCPSchema.object(MCPInfo.keys.properties)
            .merging(["additionalProperties": ["type": ["string", "null"], "description": "custom property"]])
    ) { document, input in
        let doc = try document.editor().doc
        var changes: [(key: String, value: PDFValue?)] = []
        try MCPInfo.keys.apply(input, to: { changes.append(($0, $1)) }, in: doc.store)
        for (key, value) in input.values where key != "document" && !MCPInfo.keys.contains(where: { $0.name == key }) {
            guard value.isNull || value.string != nil else { throw MCPError("\(key) must be a string or null") }
            changes.append((key, value.string.map(PDFValue.text)))
        }
        if !changes.isEmpty {
            try document.perform(String(localized: "Change Document Info")) { _ in
                for change in changes.filter({ $0.key != "ModDate" }) + changes.filter({ $0.key == "ModDate" }) {
                    doc.setInfo(change.key, change.value)
                }
            }
        }
        return .json(MCPInfo.read(document, doc))
    }
}

enum MCPLabels {
    static func keys(_ omitted: String) -> [MCPKey] {
        [
            MCPKey("S", .name(PageLabel.Style.allCases.map(\.rawValue)), "D = 1 2 3, R = I II III, r = i ii iii, A = A B C, a = a b c\(omitted)"),
            MCPKey("P", .text, "prefix"),
            MCPKey("St", .integer, "first number, default 1")
        ]
    }

    static let labels = keys(". Leave out for only the prefix")
    static let pagination = keys(" (default D)")

    @MainActor
    static func read(_ document: MCPDocument, _ doc: Doc) -> JSON {
        let ranges = doc.pageLabels.sorted { $0.key < $1.key }.map { page, label -> JSON in
            var out: [String: JSON] = ["page": .integer(page)]
            if let style = label.style { out["S"] = .string(style.rawValue) }
            if !label.prefix.isEmpty { out["P"] = .string(label.prefix) }
            if label.start != 1 { out["St"] = .integer(label.start) }
            return .object(out)
        }
        let labels = (0 ..< doc.pageCount).map { JSON.string(doc.label(at: $0) ?? String($0 + 1)) }
        return ["document": .string(document.name), "ranges": .array(ranges), "labels": .array(labels)]
    }
}

enum MCPInfo {
    static let keys = [
        MCPKey("Title", .text, ""),
        MCPKey("Author", .text, ""),
        MCPKey("Subject", .text, ""),
        MCPKey("Keywords", .text, ""),
        MCPKey("Creator", .text, ""),
        MCPKey("Producer", .text, ""),
        MCPKey("CreationDate", .date, ""),
        MCPKey("ModDate", .date, ""),
        MCPKey("Trapped", .name(["True", "False", "Unknown"]), ""),
        MCPKey("Lang", .text, "e.g. en-US")
    ]

    @MainActor
    static func read(_ document: MCPDocument, _ doc: Doc) -> JSON {
        let info = doc.store.dict(doc.store.trailer["Info"]).merging(doc.store.catalog.filter { $0.key == "Lang" }) { $1 }
        var out: [String: JSON] = ["document": .string(document.name)]
        for key in keys {
            let value = doc.store.resolve(info[key.name])
            switch key.kind {
            case .date: out[key.name] = value.text.map { text in PDFDate.date(from: text).map { .string(PDFDate.iso($0)) } ?? .string(text) }
            case .name: out[key.name] = value.name.map(JSON.string) ?? (value == .null ? nil : value.plain)
            default: out[key.name] = value.text.map(JSON.string)
            }
        }
        for (key, value) in info where !keys.contains(where: { $0.name == key }) {
            out[key] = doc.store.resolve(value).plain
        }
        return .object(out)
    }
}
