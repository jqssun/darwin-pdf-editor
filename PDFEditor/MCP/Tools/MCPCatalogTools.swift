import Foundation

extension MCPTool {
    static let catalog = MCPTool(
        name: "Catalog",
        description: "Document-wide settings, mostly for opening and printing. Without keys you get what is set. Dictionaries like ViewerPreferences are merged with what is there. The language is in Info.",
        input: MCPSchema.object(MCPCatalog.keys.properties.merging([
            "OpenAction": MCPDest.schema("page to open at", named: false, actions: true),
            "ViewerPreferences": ["type": ["object", "null"], "properties": .object(MCPCatalog.preferences.properties), "additionalProperties": false],
            "AA": MCPKey("AA", .dict(MCPCatalog.triggers), "JavaScript by trigger, e.g. {\"WP\": \"app.alert('text');\"}").schema
        ]) { $1 })
    ) { document, input in
        let doc = try document.editor().doc
        if input.values.keys.contains(where: { $0 != "document" }) {
            try document.perform(String(localized: "Document Settings")) { editor in
                let store = editor.store
                guard let root = store.root else { throw MCPError("the document has no catalog") }
                var catalog = store.catalog
                try MCPCatalog.keys.filter { !$0.isDict }.apply(input, to: { catalog[$0] = $1 }, in: store)
                for key in MCPCatalog.keys where key.isDict {
                    if let json = input.values[key.name] { catalog[key.name] = try key.merged(json, into: store.dict(catalog[key.name]), in: store) }
                }
                if let open = input.values["OpenAction"] {
                    catalog["OpenAction"] = try open.isNull ? nil : open.object != nil ? MCPDest.action(open, in: doc.store, key: "OpenAction") : MCPDest.value(open, in: doc, named: false)
                }
                if let preferences = input.values["ViewerPreferences"] {
                    guard preferences.isNull || preferences.object != nil else { throw MCPError("ViewerPreferences must be an object or null") }
                    var entries = preferences.isNull ? [:] : store.dict(catalog["ViewerPreferences"])
                    for (key, value) in try MCPCatalog.preferences.changes(preferences.object ?? [:], of: "ViewerPreferences", in: store) { entries[key] = value }
                    catalog["ViewerPreferences"] = entries.isEmpty ? nil : .dict(entries)
                }
                if let json = input.values["AA"] {
                    catalog["AA"] = MCPScripts.merged(try MCPScripts.changes(json, triggers: MCPCatalog.triggers.map(\.name)), into: store.dict(catalog["AA"]))
                }
                if let num = root.ref { store.set(num, .dict(catalog)) }
            }
        }
        return .json(MCPCatalog.read(document, doc))
    }
}

@MainActor
enum MCPCatalog {
    nonisolated static let keys = [
        MCPKey("PageLayout", .name(["SinglePage", "OneColumn", "TwoColumnLeft", "TwoColumnRight", "TwoPageLeft", "TwoPageRight"]), ""),
        MCPKey("PageMode", .name(["UseNone", "UseOutlines", "UseThumbs", "FullScreen", "UseOC", "UseAttachments"]), ""),
        MCPKey("Version", .name(["1.4", "1.5", "1.6", "1.7", "2.0"]), "only counts if higher than the one in the file header"),
        MCPKey("MarkInfo", .dict([
            MCPKey("Marked", .boolean, ""),
            MCPKey("UserProperties", .boolean, ""),
            MCPKey("Suspects", .boolean, "")
        ]), "set Marked once the document is tagged"),
        MCPKey("URI", .dict([MCPKey("Base", .text, "")]), "")
    ]

    nonisolated static let triggers = [
        MCPKey("WC", .text, ""),
        MCPKey("WS", .text, ""),
        MCPKey("DS", .text, ""),
        MCPKey("WP", .text, ""),
        MCPKey("DP", .text, "")
    ]

    nonisolated static let preferences = [
        MCPKey("HideToolbar", .boolean, ""),
        MCPKey("HideMenubar", .boolean, ""),
        MCPKey("HideWindowUI", .boolean, ""),
        MCPKey("FitWindow", .boolean, ""),
        MCPKey("CenterWindow", .boolean, ""),
        MCPKey("DisplayDocTitle", .boolean, ""),
        MCPKey("NonFullScreenPageMode", .name(["UseNone", "UseOutlines", "UseThumbs", "UseOC"]), ""),
        MCPKey("Direction", .name(["L2R", "R2L"]), ""),
        MCPKey("PrintScaling", .name(["None", "AppDefault"]), ""),
        MCPKey("Duplex", .name(["Simplex", "DuplexFlipShortEdge", "DuplexFlipLongEdge"]), ""),
        MCPKey("PickTrayByPDFSize", .boolean, ""),
        MCPKey("PrintPageRange", .numbers(nil), "1-based ranges, [1, 3, 7, 7] is 1-3 and 7"),
        MCPKey("NumCopies", .integer, "")
    ]

    static func read(_ document: MCPDocument, _ doc: Doc) -> JSON {
        let store = doc.store
        var out: [String: JSON] = ["document": .string(document.name)]
        for key in keys.map(\.name) + ["ViewerPreferences"] {
            if let value = store.catalog[key] { out[key] = store.resolve(value).plain }
        }
        let scripts = store.dict(store.catalog["AA"]).compactMapValues { FormActions.source(of: $0, store).map(JSON.string) }
        if !scripts.isEmpty { out["AA"] = .object(scripts) }
        if let open = store.catalog["OpenAction"] {
            out["OpenAction"] = store.resolve(open).dict?["S"] != nil ? store.resolve(open).plain : MCPDest.plain(open, in: doc)
        }
        return .object(out)
    }
}
