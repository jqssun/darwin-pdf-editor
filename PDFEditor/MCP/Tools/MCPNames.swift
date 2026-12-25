import Foundation

extension MCPTool {
    static let dests = MCPTool(
        name: "Dests",
        description: "Named destinations. op insert also replaces an existing one.",
        input: MCPSchema.object([
            "op": MCPSchema.string(oneOf: ["insert", "delete"]),
            "name": MCPSchema.string(),
            "Dest": MCPDest.schema("", named: false),
            "cursor": MCPSchema.cursor
        ])
    ) { document, input in
        let doc = try document.editor().doc
        guard let op = try input.string("op") else {
            try input.plain()
            return try .json(MCPNames.dests(document, doc, from: input.cursor()))
        }
        try input.refuseCursor()
        let name = try input.required("name", "a string", \.string)
        let dest: PDFValue?
        switch op {
        case "insert":
            guard let json = input.values["Dest"], !json.isNull else { throw MCPError("Dest is missing") }
            dest = try MCPDest.value(json, in: doc, named: false)
        case "delete":
            guard doc.names("Dests").value(for: Doc.key(name)) != nil || doc.store.dict(doc.store.catalog["Dests"])[name] != nil else {
                throw MCPError("unknown destination: \(name)")
            }
            dest = nil
        default:
            throw MCPError("unknown op \(op)")
        }
        try document.perform(dest == nil ? String(localized: "Delete") : String(localized: "Add Destination")) { _ in
            doc.setName(name, in: "Dests", to: dest)
            doc.updateCatalog("Dests") { $0[name] = nil }
        }
        return .json(["document": .string(document.name), dest == nil ? "deleted" : "Dests": .array([dest.map { MCPNames.dest(name, $0, in: doc) } ?? .string(name)])])
    }

    static let javaScript = MCPTool(
        name: "JavaScript",
        description: "Document-level scripts. They run when the document is opened, so a new one needs a save, close and reopen. op insert also replaces an existing one.",
        input: MCPSchema.object([
            "op": MCPSchema.string(oneOf: ["insert", "delete"]),
            "name": MCPSchema.string(),
            "JS": MCPSchema.string()
        ])
    ) { document, input in
        let doc = try document.editor().doc
        guard let op = try input.string("op") else {
            try input.plain()
            return .json(MCPNames.scripts(document, doc))
        }
        let name = try input.required("name", "a string", \.string)
        switch op {
        case "insert":
            let source = try input.required("JS", "a string", \.string)
            try document.perform(String(localized: "Add Script")) { _ in doc.setName(name, in: "JavaScript", to: doc.store.add(MCPScripts.script(source))) }
        case "delete":
            guard doc.names("JavaScript").value(for: Doc.key(name)) != nil else { throw MCPError("unknown script: \(name)") }
            try document.perform(String(localized: "Delete")) { _ in doc.setName(name, in: "JavaScript", to: nil) }
        default:
            throw MCPError("unknown op \(op)")
        }
        return .json(MCPNames.scripts(document, doc))
    }

    static let embeddedFiles = MCPTool(
        name: "EmbeddedFiles",
        description: """
        Attachments of the document. op insert attaches the file at path, or replaces the attachment with that name. op extract \
        saves one to path.

        With AFRelationship it is an associated file (AF) of pages, or of the document if you do not pass any.
        """,
        input: MCPSchema.object([
            "op": MCPSchema.string(oneOf: ["insert", "delete", "extract"]),
            "name": MCPSchema.string("default for insert: the file name"),
            "path": MCPSchema.string("insert: file to attach, as last saved on disk. extract: file to write (default: in the MCP folder)"),
            "Desc": MCPSchema.string(),
            "Subtype": MCPSchema.string("MIME type (default: by file extension)"),
            "AFRelationship": MCPSchema.string("", oneOf: MCPNames.relationships),
            "pages": MCPSchema.array(["type": "integer"], "for AFRelationship")
        ])
    ) { document, input in
        let doc = try document.editor().doc
        guard let op = try input.string("op") else {
            try input.plain()
            return .json(MCPNames.files(document, doc))
        }
        if op == "insert" {
            let path = try input.required("path", "a string", \.string)
            let name = try input.string("name")
            let desc = try input.string("Desc")
            let mime = try input.string("Subtype")
            let relation = try input.string("AFRelationship")
            if let relation, !MCPNames.relationships.contains(relation) { throw MCPError("AFRelationship must be one of \(MCPNames.relationships.joined(separator: ", "))") }
            guard relation != nil || !input.has("pages") else { throw MCPError("pages needs AFRelationship") }
            let owners = try relation == nil ? [] : input.has("pages") ? document.pages(input).compactMap { doc.page(at: $0)?.ref } : [doc.store.root].compactMap(\.self)
            try document.perform(String(localized: "Add Attachment")) { _ in
                let file = try MCPDocument.embed(path, mime: mime, in: doc)
                var spec = file.spec.dict ?? [:]
                if let desc { spec["Desc"] = .text(desc) }
                if let relation { spec["AFRelationship"] = .name(relation) }
                let ref = doc.store.add(.dict(spec))
                if let old = doc.setName(name ?? file.name, in: "EmbeddedFiles", to: ref) { MCPNames.dissociate(old, in: doc) }
                for owner in owners { doc.store.update(owner) { $0["AF"] = .array(doc.store.array($0["AF"]) + [ref]) } }
            }
            return .json(MCPNames.files(document, doc))
        }
        let name = try input.required("name", "a string", \.string)
        guard let found = doc.names("EmbeddedFiles").value(for: Doc.key(name)) else { throw MCPError("unknown attachment: \(name)") }
        switch op {
        case "delete":
            try document.perform(String(localized: "Delete")) { _ in
                doc.setName(name, in: "EmbeddedFiles", to: nil)
                MCPNames.dissociate(found, in: doc)
            }
            return .json(MCPNames.files(document, doc))
        case "extract":
            let spec = doc.store.dict(found)
            let files = doc.store.dict(spec["EF"])
            guard let stream = files["UF"] ?? files["F"], let data = try? doc.store.decoded(stream) else { throw MCPError("\(name) has no file data") }
            let file = (doc.store.resolve(spec["UF"]).text ?? doc.store.resolve(spec["F"]).text).map { ($0 as NSString).lastPathComponent } ?? name
            let url = try MCPDocument.write(data, named: file.isEmpty ? name : file, extension: nil, to: input.string("path"))
            return .json(["document": .string(document.name), "name": .string(name), "path": .string(url.path), "Size": .integer(data.count)])
        default:
            throw MCPError("unknown op \(op)")
        }
    }
}

@MainActor
enum MCPNames {
    nonisolated static let relationships = ["Source", "Data", "Alternative", "Supplement", "EncryptedPayload", "FormData", "Schema", "Unspecified"]

    static func dissociate(_ spec: PDFValue, in doc: Doc) {
        for owner in owners(of: spec, in: doc) {
            doc.store.update(owner) { dict in
                let kept = doc.store.array(dict["AF"]).filter { $0.ref != spec.ref }
                dict["AF"] = kept.isEmpty ? nil : .array(kept)
            }
        }
    }

    static func owners(of spec: PDFValue, in doc: Doc) -> [PDFValue] {
        ([doc.store.root].compactMap(\.self) + doc.pages.map(\.ref)).filter { owner in
            doc.store.array(doc.store.dict(owner)["AF"]).contains { $0.ref != nil && $0.ref == spec.ref }
        }
    }

    static func dest(_ name: String, _ value: PDFValue, in doc: Doc) -> JSON {
        [
            "name": .string(name),
            "page": doc.destination(value).map { .integer($0.page) } ?? .null,
            "Dest": MCPDest.plain(value, in: doc)
        ]
    }

    static func dests(_ document: MCPDocument, _ doc: Doc, from start: Int) -> JSON {
        let store = doc.store
        let old = store.dict(store.catalog["Dests"]).map { (name: $0.key, value: $0.value) }
        let tree = doc.names("Dests").all.map { (name: PDFValue.string($0.key).text ?? "", value: $0.value) }
        return JSON.object(["document": .string(document.name)]).merging(MCPList.entries("Dests", old + tree, from: start) { dest($0.name, $0.value, in: doc) })
    }

    static func scripts(_ document: MCPDocument, _ doc: Doc) -> JSON {
        let items = doc.names("JavaScript").all.map { entry -> JSON in
            ["name": .string(PDFValue.string(entry.key).text ?? ""), "JS": FormActions.source(of: entry.value, doc.store).map(JSON.string) ?? .null]
        }
        return ["document": .string(document.name), "JavaScript": .array(items)]
    }

    static func files(_ document: MCPDocument, _ doc: Doc) -> JSON {
        let store = doc.store
        let items = doc.names("EmbeddedFiles").all.map { entry -> JSON in
            let spec = store.dict(entry.value)
            let files = store.dict(spec["EF"])
            let stream = store.resolve(files["UF"] ?? files["F"])
            var info: [String: PDFValue] = [:]
            if case let .stream(entries, _) = stream { info = entries }
            let params = store.dict(info["Params"])
            var out: [String: JSON] = ["name": .string(PDFValue.string(entry.key).text ?? "")]
            if let text = store.resolve(spec["UF"]).text ?? store.resolve(spec["F"]).text { out["UF"] = .string(text) }
            if let text = store.resolve(spec["Desc"]).text { out["Desc"] = .string(text) }
            if let mime = store.resolve(info["Subtype"]).name { out["Subtype"] = .string(mime) }
            if let size = store.resolve(params["Size"]).int { out["Size"] = .integer(size) }
            if let date = store.resolve(params["ModDate"]).text.flatMap(PDFDate.date(from:)) { out["ModDate"] = .string(PDFDate.iso(date)) }
            if let relation = store.resolve(spec["AFRelationship"]).name { out["AFRelationship"] = .string(relation) }
            let owners = owners(of: entry.value, in: doc)
            if !owners.isEmpty {
                out["AF"] = .array(owners.map { owner in owner.ref == store.root?.ref ? .string("document") : doc.index(of: owner).map { .integer($0) } ?? .null })
            }
            return .object(out)
        }
        return ["document": .string(document.name), "EmbeddedFiles": .array(items)]
    }
}
