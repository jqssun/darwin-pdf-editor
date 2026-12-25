import Foundation

@MainActor
enum MCPDest {
    nonisolated static let params: KeyValuePairs = [
        "XYZ": ["left", "top", "zoom"], "Fit": [], "FitH": ["top"], "FitV": ["left"],
        "FitR": ["left", "bottom", "right", "top"], "FitB": [], "FitBH": ["top"], "FitBV": ["left"]
    ]

    nonisolated static let forms = params.map { type, names in "[" + (["page", "\"\(type)\""] + names).joined(separator: ", ") + "]" }.joined(separator: ", ")

    nonisolated static func schema(_ about: String, named: Bool, actions: Bool = false) -> JSON {
        let explicit: JSON = ["type": "array", "items": ["type": ["integer", "number", "string", "null"]], "minItems": 2]
        let kinds: [JSON] = [["type": "integer"], explicit] + (named ? [["type": "string"]] : []) + (actions ? [["type": "object"]] : []) + [["type": "null"]]
        let names = named ? "page index, explicit destination or a name from Dests. " : ""
        let action = actions ? ", or an action (qpdf JSON), e.g. {\"/S\": \"/Named\", \"/N\": \"/NextPage\"} or {\"/S\": \"/JavaScript\", \"/JS\": \"u:app.alert('text');\"}" : ""
        return MCPSchema.described(["anyOf": .array(kinds)], (names + about + action).trimmingCharacters(in: .whitespaces))
    }

    nonisolated static let keys: [String: JSON] = [
        "Dest": schema("Replaces A", named: true),
        "A": MCPSchema.any("action (qpdf JSON), e.g. {\"/S\": \"/Named\", \"/N\": \"/NextPage\"}. Replaces Dest"),
        "URI": MCPSchema.string("web address, short for a URI action in A")
    ]

    nonisolated static let targets = ["Dest", "A", "URI"]

    static func target(_ input: MCPInput, in doc: Doc) throws -> [String: PDFValue?]? {
        let given = targets.filter { input.values[$0] != nil }
        guard given.count < 2 else { throw MCPError("pass only one of Dest, A and URI") }
        switch given.first {
        case "Dest":
            guard let json = input.values["Dest"], !json.isNull else { return ["Dest": nil] }
            return ["Dest": try value(json, in: doc, named: true), "A": nil]
        case "A":
            guard let json = input.values["A"], !json.isNull else { return ["A": nil] }
            return ["A": try action(json, in: doc.store), "Dest": nil]
        case "URI":
            return ["A": LinkEditing.uri(try input.required("URI", "a string", \.string)), "Dest": nil]
        default:
            return nil
        }
    }

    nonisolated static func action(_ json: JSON, in store: PDFStore, key: String = "A") throws -> PDFValue {
        let action = try PDFValue(json: json, in: store)
        guard store.resolve(action).dict?["S"] != nil else { throw MCPError("\(key) must be an action (qpdf JSON), e.g. {\"/S\": \"/URI\", \"/URI\": \"u:https://example.com\"}") }
        return action
    }

    static func value(_ json: JSON, in doc: Doc, named: Bool) throws -> PDFValue {
        if let index = json.int { return .array([try _page(index, in: doc), .name("Fit")]) }
        if let name = json.string {
            let names: [PDFValue] = [.string(Doc.key(name)), .name(name)]
            if named, let dest = names.first(where: { doc.destination($0) != nil }) { return dest }
            if let index = Int(name) { return .array([try _page(index, in: doc), .name("Fit")]) }
            guard named else { throw MCPError("names do not work here, pass a page index or an array like [0, \"Fit\"]") }
            throw MCPError("unknown destination: \(name)")
        }
        let wrong = MCPError("a destination is a page index\(named ? ", a name" : "") or one of " + forms)
        guard let items = json.array, items.count >= 2, let index = items[0].int, let type = items[1].string?.pdfName,
              let names = params.first(where: { $0.key == type })?.value else { throw wrong }
        guard items.count == names.count + 2 else { throw MCPError("\(type) takes \(names.isEmpty ? "only a page" : "page, " + names.joined(separator: ", "))") }
        let numbers = try items.dropFirst(2).map { item -> PDFValue in
            if item.isNull { return .null }
            guard let number = item.number else { throw wrong }
            return PDFValue(number: number)
        }
        return .array([try _page(index, in: doc), .name(type)] + numbers)
    }

    static func plain(_ value: PDFValue?, in doc: Doc) -> JSON {
        let store = doc.store
        var target = store.resolve(value)
        if let name = target.name { return .string(name) }
        if target.data != nil { return target.text.map(JSON.string) ?? .null }
        if let inner = target.dict?["D"] { target = store.resolve(inner) }
        guard let items = target.array, let first = items.first else { return target.plain }
        let page = doc.index(of: first).map { JSON.integer($0) } ?? store.resolve(first).plain
        return .array([page] + items.dropFirst().map { store.resolve($0).plain })
    }

    private static func _page(_ index: Int, in doc: Doc) throws -> PDFValue {
        doc.store.ref(doc.order[try doc.checked(index, "Destination page")])
    }
}
