import Foundation

extension MCPTool {
    static let ocProperties = MCPTool(
        name: "OCProperties",
        description: """
        Layers (optional content groups). Pass obj to change them. op insert adds one, op delete removes them but not what is on \
        them.

        To put an annotation on a layer, set its OC. The Link and Redact tools do not have that key, use Annots for those. Links \
        and push buttons can switch layers with an action like {"/S": "/SetOCGState", "/State": ["/Toggle", "1 0 R"]}.
        """,
        input: MCPSchema.object((MCPLayers.keys + [MCPLayers.usage]).properties.merging([
            "op": MCPSchema.string(oneOf: ["insert", "delete"]),
            "obj": MCPSchema.objects(""),
            "ON": MCPSchema.boolean("visible when the document opens"),
            "Locked": MCPSchema.boolean("cannot be switched by the user")
        ]) { $1 })
    ) { document, input in
        let doc = try document.editor().doc
        let groups = MCPLayers.groups(doc)
        let nums = try document.objects(input)
        if let bad = nums?.first(where: { !groups.contains($0) }) { throw MCPError("object \(bad) is not a layer") }
        switch try input.string("op") {
        case nil:
            guard let nums else {
                try input.plain("op or obj")
                return .json(MCPLayers.read(document, doc))
            }
            try document.perform(String(localized: "Layers")) { _ in try MCPLayers.set(nums, input, in: doc) }
        case "insert":
            guard try input.string("Name")?.isEmpty == false else { throw MCPError("Name is missing") }
            try document.perform(String(localized: "Add Layer")) { _ in
                guard let num = doc.store.add(.dict(["Type": .name("OCG"), "Name": .text("")])).ref else { return }
                doc.updateCatalog("OCProperties") { properties in
                    properties["OCGs"] = .array(doc.store.array(properties["OCGs"]) + [doc.store.ref(num)])
                    var config = doc.store.dict(properties["D"])
                    config["Order"] = .array(doc.store.array(config["Order"]) + [doc.store.ref(num)])
                    properties["D"] = .dict(config)
                }
                try MCPLayers.set([num], input, in: doc)
            }
        case "delete":
            guard let nums else { throw MCPError("obj is missing") }
            try document.perform(String(localized: "Delete")) { _ in MCPLayers.remove(Set(nums), from: doc) }
        case let op?:
            throw MCPError("unknown op \(op)")
        }
        return .json(MCPLayers.read(document, doc))
    }
}

@MainActor
enum MCPLayers {
    nonisolated static let events = ["Export", "Print", "View"]

    nonisolated static let keys = [
        MCPKey("Name", .text, ""),
        MCPKey("Intent", .names(["View", "Design"], nil), "")
    ]

    nonisolated static let uses = [
        MCPKey("View", .dict([MCPKey("ViewState", .name(["ON", "OFF"]), "")]), ""),
        MCPKey("Print", .dict([
            MCPKey("PrintState", .name(["ON", "OFF"]), ""),
            MCPKey("Subtype", .name([]), "e.g. Watermark")
        ]), ""),
        MCPKey("Export", .dict([MCPKey("ExportState", .name(["ON", "OFF"]), "")]), "")
    ]

    nonisolated static let usage = MCPKey("Usage", .dict(uses), "suggested state on screen, in print and in exports")

    static func groups(_ doc: Doc) -> [Int] {
        doc.store.array(doc.store.dict(doc.store.catalog["OCProperties"])["OCGs"]).compactMap(\.ref)
    }

    static func read(_ document: MCPDocument, _ doc: Doc) -> JSON {
        let store = doc.store
        let config = store.dict(store.dict(store.catalog["OCProperties"])["D"])
        let listed = { (key: String) in Set(store.array(config[key]).compactMap(\.ref)) }
        let (on, off, locked) = (listed("ON"), listed("OFF"), listed("Locked"))
        let base = store.resolve(config["BaseState"]).name ?? "ON"
        let items = groups(doc).map { num -> JSON in
            let group = store.dict(store.ref(num))
            var out: [String: JSON] = [
                "obj": .integer(num),
                "Name": .string(store.resolve(group["Name"]).text ?? ""),
                "ON": .bool(off.contains(num) ? false : on.contains(num) || base != "OFF"),
                "Locked": .bool(locked.contains(num))
            ]
            for key in ["Intent", "Usage"] {
                if let value = group[key] { out[key] = store.resolve(value).plain }
            }
            return .object(out)
        }
        return ["document": .string(document.name), "OCGs": .array(items)]
    }

    static func set(_ nums: [Int], _ input: MCPInput, in doc: Doc) throws {
        let store = doc.store
        var changes: [String: PDFValue?] = [:]
        try keys.apply(input, to: { changes.updateValue($1, forKey: $0) }, in: store)
        let shown = try input.bool("ON"), locked = try input.bool("Locked")
        let usage = try input.values["Usage"].map { json -> [String: PDFValue?] in
            guard let entries = json.isNull ? [:] : json.object else { throw MCPError("Usage must be an object with View, Print or Export") }
            return try entries.reduce(into: [:]) { out, entry in
                guard let key = uses.first(where: { $0.name == entry.key }) else { throw MCPError("unknown key \(entry.key) in Usage (View, Print, Export)") }
                out.updateValue(try key.value(entry.value, in: store), forKey: entry.key)
            }
        }
        for num in nums {
            store.update(store.ref(num)) { group in
                for (key, value) in changes { group[key] = value }
                guard let usage else { return }
                var merged = input.values["Usage"]?.isNull == true ? [:] : store.dict(group["Usage"])
                for (key, value) in usage { merged[key] = value }
                group["Usage"] = merged.isEmpty ? nil : .dict(merged)
            }
        }
        doc.updateCatalog("OCProperties") { properties in
            var config = store.dict(properties["D"])
            let base = store.resolve(config["BaseState"]).name ?? "ON"
            for num in nums {
                let ref = store.ref(num)
                if let shown {
                    _list(&config, "ON", ref, shown && base == "OFF", in: store)
                    _list(&config, "OFF", ref, !shown, in: store)
                }
                if let locked { _list(&config, "Locked", ref, locked, in: store) }
                let uses = store.dict(store.dict(ref)["Usage"])
                for event in events { _auto(&config, event, ref, uses[event] != nil, in: store) }
            }
            properties["D"] = .dict(config)
        }
    }

    static func remove(_ nums: Set<Int>, from doc: Doc) {
        let store = doc.store
        let kept = { (value: PDFValue?) in Self._without(nums, store.resolve(value)) }
        doc.updateCatalog("OCProperties") { properties in
            properties["OCGs"] = kept(properties["OCGs"])
            var config = store.dict(properties["D"])
            for key in ["ON", "OFF", "Locked", "Order", "RBGroups"] where config[key] != nil { config[key] = kept(config[key]) }
            let auto = store.array(config["AS"]).map(store.dict).map { $0.merging(["OCGs": kept($0["OCGs"])]) { $1 } }.filter { !store.array($0["OCGs"]).isEmpty }
            config["AS"] = auto.isEmpty ? nil : .array(auto.map(PDFValue.dict))
            properties["D"] = .dict(config)
        }
        if groups(doc).isEmpty, let root = store.root { store.update(root) { $0["OCProperties"] = nil } }
        for page in doc.pages {
            for annot in page.annots where annot.dict["OC"]?.ref.map(nums.contains) == true { annot["OC"] = nil }
        }
    }

    private static func _list(_ config: inout [String: PDFValue], _ key: String, _ ref: PDFValue, _ member: Bool, in store: PDFStore) {
        let items = store.array(config[key]).filter { $0.ref != ref.ref } + (member ? [ref] : [])
        config[key] = items.isEmpty ? nil : .array(items)
    }

    private static func _auto(_ config: inout [String: PDFValue], _ event: String, _ ref: PDFValue, _ member: Bool, in store: PDFStore) {
        var entries = store.array(config["AS"]).map(store.dict)
        let at = entries.firstIndex { store.resolve($0["Event"]).name == event && store.array($0["Category"]).contains(.name(event)) }
        guard member || at != nil else { return }
        var entry = at.map { entries[$0] } ?? ["Event": .name(event), "Category": .array([.name(event)])]
        let groups = store.array(entry["OCGs"]).filter { $0.ref != ref.ref } + (member ? [ref] : [])
        entry["OCGs"] = .array(groups)
        switch (at, groups.isEmpty) {
        case let (at?, true): entries.remove(at: at)
        case let (at?, false): entries[at] = entry
        case (nil, _): entries.append(entry)
        }
        config["AS"] = entries.isEmpty ? nil : .array(entries.map(PDFValue.dict))
    }

    private static func _without(_ nums: Set<Int>, _ value: PDFValue) -> PDFValue {
        guard let items = value.array else { return value }
        return .array(items.filter { !($0.ref.map(nums.contains) ?? false) }.map { $0.array == nil ? $0 : _without(nums, $0) })
    }
}
