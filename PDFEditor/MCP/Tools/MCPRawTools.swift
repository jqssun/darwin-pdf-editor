import Foundation

extension MCPTool {
    static let raw = [trailer, obj]

    static let trailer = MCPTool(
        name: "trailer",
        description: """
        Raw access to the PDF objects. path is a JSON Pointer from the trailer and follows references: /Root/PageMode, \
        /Info/Title, /Root/Pages/Kids/0. Pass value to write, null to remove the key.

        If the path ends at a reference, you read the object behind it (obj is its number), but writing replaces the reference.

        Only that one value is written. A new /Info/Title for example is not in the XMP metadata, unlike with Info. Pass stream \
        data uncompressed, Length and Filter are set for you.
        """,
        input: MCPSchema.object([
            "path": MCPSchema.string("default: the whole trailer"),
            "value": MCPSchema.any("qpdf JSON"),
            "data": MCPSchema.boolean("also return the decoded stream, as text or base64")
        ])
    ) { document, input in
        try MCPRaw(document, input).run(nil)
    }

    static let obj = MCPTool(
        name: "obj",
        description: "Like trailer, but path starts at object obj. value without obj adds a new object.",
        input: MCPSchema.object([
            "obj": MCPSchema.integer(),
            "path": MCPSchema.string("e.g. /MediaBox or /Annots/0, or /Annots/- to append (default: the whole object)"),
            "value": MCPSchema.any("qpdf JSON"),
            "data": MCPSchema.boolean("also return the decoded stream, as text or base64")
        ])
    ) { document, input in
        let raw = try MCPRaw(document, input)
        guard let num = try input.int("obj") else {
            guard let value = input.values["value"] else { throw MCPError("pass obj or value") }
            var added = 0
            try raw.document.perform(String(localized: "Add Object")) { editor in added = try editor.store.add(PDFValue(json: value, in: editor.store)).ref ?? 0 }
            return .json(["document": .string(raw.document.name), "obj": .integer(added)])
        }
        guard try raw.document.editor().store.object(num) != nil else { throw MCPError("object \(num) does not exist") }
        return try raw.run(num)
    }
}

@MainActor
private struct MCPRaw {
    let document: MCPDocument
    let tokens: [String]
    let input: MCPInput

    private static let guarded: Set = ["Encrypt", "Size", "Prev", "XRefStm"]

    init(_ document: MCPDocument, _ input: MCPInput) throws {
        self.document = document
        self.input = input
        let path = try input.string("path") ?? ""
        guard path.isEmpty || path.hasPrefix("/") else { throw MCPError("path must start with /") }
        tokens = path.split(separator: "/", omittingEmptySubsequences: false).dropFirst()
            .map { $0.replacingOccurrences(of: "~1", with: "/").replacingOccurrences(of: "~0", with: "~") }
    }

    func run(_ num: Int?) throws -> MCPOutput {
        let store = try document.editor().store
        guard let json = input.values["value"] else { return try .json(.object(_read(store, num))) }
        if num == nil, let first = tokens.first, Self.guarded.contains(first) {
            throw MCPError(first == "Encrypt" ? "use the Encrypt tool to protect a copy" : "/\(first) is written by \(PDFEditorApp.name) on save")
        }
        if let num, store.trailer["Encrypt"]?.ref == num { throw MCPError("object \(num) is the encryption dictionary, use the Encrypt tool to protect a copy") }
        var written: Int?
        var stored: PDFValue?
        try document.perform(String(localized: "Edit Object")) { editor in
            var value = try PDFValue(json: json, in: editor.store)
            if !tokens.isEmpty, case .stream = value { value = editor.store.add(value) }
            stored = json.isNull ? nil : value
            written = try _write(editor.store, num.map(Target.object) ?? .trailer, tokens[...], stored)
            editor.formFiller.reloadScripts()
        }
        var out = try _read(store, num, resolving: false)
        out["obj"] = written.map { .integer($0) }
        if tokens.last == "-" || stored == nil {
            out["value"] = stored?.json ?? .null
        } else if !tokens.isEmpty, out["value"] != stored?.json {
            out["note"] = "the app recalculated this value"
        }
        return .json(.object(out.merging(["document": .string(document.name)]) { $1 }))
    }

    private enum Target {
        case trailer
        case object(Int)
    }

    private func _root(_ store: PDFStore, _ target: Target) -> PDFValue {
        switch target {
        case .trailer: .dict(store.trailer)
        case let .object(num): store.object(num) ?? .null
        }
    }

    private func _read(_ store: PDFStore, _ num: Int?, resolving: Bool = true) throws -> [String: JSON] {
        var value = _root(store, num.map(Target.object) ?? .trailer)
        for (index, token) in tokens.enumerated() {
            guard let child = Self._child(store.resolve(value), token) else {
                guard index == tokens.count - 1 else { throw MCPError("\(token) in path not found") }
                return ["value": .null]
            }
            value = child
        }
        var result: [String: JSON] = ["value": resolving ? store.resolve(value).json : value.json]
        if resolving, case let .ref(ref, _) = value { result["obj"] = .integer(ref) }
        if try input.bool("data") == true, case let .stream(entries, _) = store.resolve(value) {
            let data = (try? store.decoded(value)) ?? Data()
            let text = String(data: data, encoding: .utf8)
            result["value"] = ["stream": ["dict": PDFValue.dict(entries).json, text == nil ? "data" : "text": .string(text ?? data.base64EncodedString())]]
        }
        return result
    }

    private func _write(_ store: PDFStore, _ target: Target, _ tokens: ArraySlice<String>, _ value: PDFValue?) throws -> Int? {
        guard !tokens.isEmpty else {
            guard case let .object(num) = target else { throw MCPError("the trailer cannot be replaced, only its keys") }
            store.set(num, value ?? .null)
            return num
        }
        switch try Self._update(_root(store, target), tokens, value) {
        case let .redirect(num, rest):
            return try _write(store, .object(num), rest, value)
        case let .updated(root):
            switch target {
            case .trailer:
                if let key = tokens.first { store.setTrailer(key, root[key]) }
                return nil
            case let .object(num):
                store.set(num, root)
                return num
            }
        }
    }

    private enum Step {
        case updated(PDFValue)
        case redirect(Int, ArraySlice<String>)
    }

    private static func _update(_ container: PDFValue, _ tokens: ArraySlice<String>, _ value: PDFValue?) throws -> Step {
        guard let token = tokens.first else { return .updated(value ?? .null) }
        let rest = tokens.dropFirst()
        if !rest.isEmpty, let child = _child(container, token), case let .ref(num, _) = child { return .redirect(num, rest) }
        let next: PDFValue?
        if rest.isEmpty {
            next = value
        } else {
            guard let child = _child(container, token) else { throw MCPError("\(token) in path not found") }
            switch try _update(child, rest, value) {
            case let .updated(updated): next = updated
            case let redirect: return redirect
            }
        }
        switch container {
        case var .dict(entries):
            entries[token] = next
            return .updated(.dict(entries))
        case .stream(var entries, let data):
            entries[token] = next
            return .updated(.stream(entries, data))
        case var .array(items):
            if token == "-", let next { items.append(next); return .updated(.array(items)) }
            guard let index = Int(token), items.indices.contains(index) else { throw MCPError("index \(token) is out of range (\(items.count) items)") }
            if let next { items[index] = next } else { items.remove(at: index) }
            return .updated(.array(items))
        default:
            throw MCPError("\(token) is not in a dictionary or array")
        }
    }

    private static func _child(_ container: PDFValue, _ token: String) -> PDFValue? {
        switch container {
        case let .dict(entries), let .stream(entries, _): entries[token]
        case let .array(items): Int(token).flatMap { items.indices.contains($0) ? items[$0] : nil }
        default: nil
        }
    }
}
