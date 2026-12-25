import PDFKit

extension MCPTool {
    static let content = [_string, _findString, _rendering, contents, _encrypt, _saveFlattened]

    private static let _string = MCPTool(
        name: "string",
        description: "Text of each page.",
        input: MCPSchema.object(["page": MCPSchema.page, "pages": MCPSchema.pages, "cursor": MCPSchema.cursor]),
        readOnly: true
    ) { document, input in
        let editor = try document.editor()
        return try .json(.object(MCPList.entries("pages", document.pages(input), from: input.cursor()) { index in
            ["page": .integer(index), "text": .string(editor.textPage(at: index)?.string ?? "")]
        }))
    }

    private static let _findString = MCPTool(
        name: "findString",
        description: "Finds a phrase in the page text, case-insensitive. Matches come with QuadPoints per line, a Rect and some context.",
        input: MCPSchema.object([
            "string": MCPSchema.string(),
            "page": MCPSchema.integer("default: all pages"),
            "cursor": MCPSchema.cursor
        ], required: ["string"]),
        readOnly: true
    ) { document, input in
        let editor = try document.editor()
        let query = try input.required("string", "a string", \.string)
        let found = try document.pages(input).lazy.flatMap { index in editor.matches(query, on: index).map { (index: index, selection: $0) } }
        return try .json(.object(MCPList.entries("matches", found, from: input.cursor()) { _match($0.selection, at: $0.index, in: editor) }))
    }

    private static let _rendering = MCPTool(
        name: "Rendering",
        description: "Page as a PNG with its annotations, cropped and rotated like on screen. Layers are drawn even if they are off. scale in the result is pixels per point.",
        input: MCPSchema.object([
            "page": MCPSchema.page,
            "dpi": MCPSchema.number("18-600, default 72")
        ], required: ["page"]),
        readOnly: true
    ) { document, input in
        let editor = try document.editor()
        let (index, page) = try document.page(input)
        let dpi = try input.number("dpi") ?? 72
        guard (18 ... 600).contains(dpi) else { throw MCPError("dpi must be 18-600") }
        let data = try Exporter.image(of: page, with: PageDrawing(editor: editor), as: .png, dpi: dpi)
        return .image(data, mime: "image/png", json: [
            "document": .string(document.name),
            "page": .integer(index),
            "CropBox": PDFValue.rect(page.cropBox).plain,
            "Rotate": .integer(page.rotation),
            "scale": .number(dpi / 72)
        ])
    }

    private static let _encrypt = MCPTool(
        name: "Encrypt",
        description: "Writes an encrypted copy (AES-256), unsaved changes included. Restricting permissions takes an ownerPassword that is not the userPassword. With neither of them the copy is not encrypted.",
        input: MCPSchema.object([
            "path": MCPSchema.destination,
            "userPassword": MCPSchema.string("for opening the copy, leave out if anyone may open it"),
            "ownerPassword": MCPSchema.string("for full access (default: same as userPassword)"),
            "permissions": MCPSchema.object(Dictionary(uniqueKeysWithValues: _permissions.map { ($0.name, MCPSchema.boolean("bit \($0.bit)")) }))
                .merging(["description": "what readers may do. The rest stays as in P, or as in the open document"]),
            "P": MCPSchema.integer("permissions as a bit mask, -4 allows everything")
        ])
    ) { document, input in
        let editor = try document.editor()
        guard !editor.doc.isSigned else {
            throw MCPError("\(document.name) is signed, encrypting would break the signatures")
        }
        let user = try input.string("userPassword") ?? ""
        let owner = try input.string("ownerPassword") ?? ""
        var granted = try input.int("P").map { CGPDFAccessPermissions(p: $0, revision: 6) } ?? editor.doc.permissions
        for (name, on) in try input.value("permissions", "an object of permission names to true or false", \.object) ?? [:] {
            guard let flag = _permissions.first(where: { $0.name == name })?.flag, let on = on.bool else {
                throw MCPError("permissions takes true or false for \(_permissions.map(\.name).joined(separator: ", "))")
            }
            if on { granted.insert(flag) } else { granted.remove(flag) }
        }
        var draft = ProtectionDraft(permissions: granted)
        draft.locks = !user.isEmpty
        (draft.user, draft.userCheck, draft.owner, draft.ownerCheck) = (user, user, owner, owner)
        if let problem = draft.problem { throw MCPError(problem) }
        let data = try Exporter.protected(Exporter.copy(of: editor).store.data(), draft.protection, current: editor.doc.password)
        let written = try PDFStore(data: data, password: owner.isEmpty ? user : owner)
        let encrypt = written.dict(written.trailer["Encrypt"])
        let name = encrypt.isEmpty ? String(localized: "\(document._base) (Unencrypted)") : String(localized: "\(document._base) (Encrypted)")
        let url = try MCPDocument.write(data, named: name, to: input.string("path"))
        var out: [String: JSON] = ["document": .string(document.name), "path": .string(url.path), "encrypted": .bool(!encrypt.isEmpty)]
        for key in ["P", "R", "V"] {
            if let value = encrypt[key] { out[key] = written.resolve(value).plain }
        }
        if let p = written.resolve(encrypt["P"]).int {
            let granted = CGPDFAccessPermissions(p: p, revision: written.resolve(encrypt["R"]).int ?? 6)
            out["permissions"] = .object(Dictionary(uniqueKeysWithValues: _permissions.map { ($0.name, .bool(granted.contains($0.flag))) }))
        }
        return .json(.object(out))
    }

    private static let _saveFlattened = MCPTool(
        name: "saveFlattened",
        description: """
        Writes a flattened copy, unsaved changes included. Form fields and annotations that print become part of the page. Links, \
        sounds and sticky notes are kept, annotations that do not print are dropped. A comment on a highlight becomes a sticky \
        note.
        """,
        input: MCPSchema.object(["path": MCPSchema.destination])
    ) { document, input in
        let data = try Flattener.flatten(Exporter.copy(of: document.editor()))
        let url = try MCPDocument.write(data, named: String(localized: "\(document._base) (Flattened)"), to: input.string("path"))
        return .json(["document": .string(document.name), "path": .string(url.path)])
    }

    private static let _permissions: [(name: String, flag: CGPDFAccessPermissions, bit: Int)] = [
        ("allowsLowQualityPrinting", .allowsLowQualityPrinting, 3), ("allowsHighQualityPrinting", .allowsHighQualityPrinting, 12),
        ("allowsDocumentChanges", .allowsDocumentChanges, 4), ("allowsDocumentAssembly", .allowsDocumentAssembly, 11),
        ("allowsContentCopying", .allowsContentCopying, 5), ("allowsContentAccessibility", .allowsContentAccessibility, 10),
        ("allowsCommenting", .allowsCommenting, 6), ("allowsFormFieldEntry", .allowsFormFieldEntry, 9)
    ]

    @MainActor
    private static func _match(_ selection: PDFSelection, at index: Int, in editor: DocumentEditor) -> JSON? {
        let lines = selection.lineRects(at: index).filter { !$0.isEmpty }
        guard !lines.isEmpty, let page = editor.textPage(at: index) else { return nil }
        let turn = selection.turn(at: index)
        let range = selection.range(at: 0, on: page)
        let text = (page.string ?? "") as NSString
        return [
            "page": .integer(index),
            "QuadPoints": .array(lines.flatMap { Quad($0, turn: turn).stored.map(JSON.number) }),
            "Rect": PDFValue.rect(lines.reduce(CGRect.null) { $0.union($1) }).plain,
            "match": .string(selection.string ?? ""),
            "context": .string(range.location == NSNotFound ? selection.string ?? "" : String(text.snippet(range).characters))
        ]
    }

}

private extension MCPDocument {
    var _base: String {
        (name as NSString).deletingPathExtension
    }
}
