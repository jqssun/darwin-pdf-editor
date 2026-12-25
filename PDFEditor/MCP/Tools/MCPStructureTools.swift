import Foundation

extension MCPTool {
    static let structure = [pages, outlines, pageLabels, info, pagination, dests, javaScript, embeddedFiles, ocProperties, threads, pageResize, scanTool]

    static let pages = MCPTool(
        name: "Pages",
        description: """
        Lists pages, or sets their keys (Rotate, CropBox and so on).

        op insert adds a blank page, the pages of another PDF (path) or copies of pages in this one (pages). {"op": "insert", \
        "pages": [1]} duplicates the second page. op move gives page a new index (to). op extract writes pages to a new PDF, they \
        also stay in this one. Links and outline items follow their pages.
        """,
        input: MCPSchema.object(MCPStructure.keys.properties.merging([
            "op": MCPSchema.string(oneOf: ["insert", "delete", "move", "extract"]),
            "pages": MCPSchema.array(["type": "integer"], "default for listing: all. insert: the ones to copy, from path or this document"),
            "page": MCPSchema.integer("0-based. insert: index of the first new page, by default at the end, or after the last one copied for duplicates"),
            "to": MCPSchema.integer("move: new index"),
            "path": MCPSchema.string("insert: the other PDF. extract: file to write (default: in the MCP folder)"),
            "password": MCPSchema.string("of the PDF at path"),
            "cursor": MCPSchema.cursor
        ]) { $1 })
    ) { document, input in
        let doc = try document.editor().doc
        let op = try input.string("op")
        guard op != nil || MCPStructure.keys.contains(where: { input.values[$0.name] != nil }) else {
            return try .json(MCPStructure.pages(document, document.pages(input), from: input.cursor()))
        }
        try input.refuseCursor()
        switch op {
        case nil:
            let indices = try MCPStructure.targets(document, input)
            let edited = Set(MCPStructure.keys.map(\.name).filter { input.values[$0] != nil })
            let name = edited == ["Rotate"] ? String(localized: "Rotate")
                : edited.isSubset(of: MCPStructure.boxes) ? String(localized: "Page Boxes") : String(localized: "Page Properties")
            try document.perform(name) { _ in
                var changes: [(key: String, value: PDFValue?)] = []
                try MCPStructure.keys.filter { $0.name != "AA" }.apply(input, to: { changes.append(($0, $1)) }, in: doc.store)
                let actions = try input.values["AA"].map { try MCPScripts.changes($0, triggers: ["O", "C"], actions: doc.store) }
                for change in changes {
                    if change.key == "Rotate", change.value?.int.map({ $0 % 90 == 0 }) != true { throw MCPError("Rotate must be a multiple of 90") }
                    if change.key == "MediaBox", change.value == nil { throw MCPError("MediaBox cannot be removed") }
                    if change.key == "Trans", let trans = change.value?.dict { try MCPStructure.validate(trans) }
                }
                for page in indices.compactMap(doc.page(at:)) {
                    for change in changes {
                        if change.key == "Rotate" {
                            page.setRotation(change.value?.int ?? 0)
                        } else {
                            page.store.update(page.ref) { $0[change.key] = change.value }
                        }
                    }
                    if let actions { page.store.update(page.ref) { $0["AA"] = MCPScripts.merged(actions, into: page.store.dict($0["AA"])) } }
                }
            }
            return .json(MCPStructure.pages(document, indices))
        case "insert":
            let path = try input.string("path")
            let source = try path.map { try MCPDocument.source($0, password: input.string("password") ?? "") } ?? doc
            let copied = try input.value("pages", "an array of 0-based page indices", \.ints)?.map { try source.checked($0) }
            let at = try doc.checked(input.int("page") ?? (path == nil ? copied.map { ($0.max() ?? 0) + 1 } : nil) ?? doc.pageCount, through: doc.pageCount)
            let before = doc.pageCount
            if let copied {
                let picked = try Doc(data: Doc.extracted(copied.compactMap(source.page(at:))))
                try document.perform(path == nil ? String(localized: "Duplicate") : String(localized: "Append File")) { _ in doc.adopt(picked, at: at) }
            } else if path != nil {
                try document.perform(String(localized: "Append File")) { _ in doc.adopt(source, at: at) }
            } else {
                let media = try input.rect("MediaBox")
                try document.perform(String(localized: "Insert Page")) { _ in doc.insertBlank(at: at, media: media) }
            }
            let end = at + doc.pageCount - before
            return .json(MCPStructure.pages(document, 0 ..< end, from: at).merging(["inserted": .array((at ..< end).map(JSON.integer))]))
        case "delete":
            let indices = try MCPStructure.targets(document, input)
            guard Set(indices).count < doc.pageCount else { throw MCPError("cannot delete all pages") }
            let gone = indices.compactMap(doc.page(at:))
            try document.perform(String(localized: "Delete")) { _ in doc.remove(gone) }
            return .json(["document": .string(document.name), "pageCount": .integer(doc.pageCount), "deleted": .array(Set(indices).sorted().map(JSON.integer))])
        case "move":
            let (from, page) = try document.page(input)
            let to = try doc.checked(input.required("to", "a 0-based page index", \.int), "to")
            try document.perform(String(localized: "Move")) { _ in doc.move(page, to: from < to ? to + 1 : to) }
            return .json(MCPStructure.pages(document, [to]))
        case "extract":
            let indices = try MCPStructure.targets(document, input)
            let name = (PageTools.extractName(document.name, pages: IndexSet(indices)) as NSString).deletingPathExtension
            let url = try MCPDocument.write(Doc.extracted(indices.compactMap(doc.page(at:))), named: name, to: input.string("path"))
            return .json(["document": .string(document.name), "path": .string(url.path), "pages": .array(indices.map { .integer($0) })])
        case let op?:
            throw MCPError("unknown op \(op)")
        }
    }
}

@MainActor
enum MCPStructure {
    nonisolated static let boxes: Set = ["MediaBox", "CropBox", "BleedBox", "TrimBox", "ArtBox"]

    nonisolated static let transition = [
        MCPKey("S", .name(["Split", "Blinds", "Box", "Wipe", "Dissolve", "Glitter", "R", "Fly", "Push", "Cover", "Uncover", "Fade"]), "default R (no effect)"),
        MCPKey("D", .number, "seconds, default 1"),
        MCPKey("Dm", .name(["H", "V"]), "Split, Blinds: horizontal or vertical"),
        MCPKey("M", .name(["I", "O"]), "Split, Box, Fly: inward or outward"),
        MCPKey("Di", .value, "direction in degrees, 0 = left to right, 270 = top to bottom. Fly also takes \"/None\", with the slash"),
        MCPKey("SS", .number, "Fly: scale at the start or end, default 1"),
        MCPKey("B", .boolean, "")
    ]

    nonisolated static let keys = [
        MCPKey("Rotate", .integer, "0, 90, 180 or 270 clockwise (absolute)"),
        MCPKey("MediaBox", .rect, "insert: size of the blank page (default: like the page before)"),
        MCPKey("CropBox", .rect, ""),
        MCPKey("BleedBox", .rect, ""),
        MCPKey("TrimBox", .rect, ""),
        MCPKey("ArtBox", .rect, ""),
        MCPKey("Dur", .number, "seconds the page stays in a presentation"),
        MCPKey("Trans", .dict(transition), "transition in a presentation. Replaces the whole Trans"),
        MCPKey("Tabs", .name(["R", "C", "S", "A", "W"]), "tab order: rows, columns, structure, annotations, widgets"),
        MCPKey("UserUnit", .number, "e.g. 2 to show the page at twice the size"),
        MCPKey("AA", .dict([
            MCPKey("O", .script, ""),
            MCPKey("C", .script, "")
        ]), "on page open (O) or close (C). JavaScript, e.g. {\"C\": \"app.alert('text');\"}, or an action (qpdf JSON), e.g. {\"O\": {\"/S\": \"/ResetForm\"}}")
    ]

    static func validate(_ trans: [String: PDFValue]) throws {
        guard let direction = trans["Di"] else { return }
        let style = trans["S"]?.name ?? "R"
        let allowed: Bool = switch (direction.int, direction.name) {
        case (0?, _), (270?, _): ["Wipe", "Glitter", "Fly", "Cover", "Uncover", "Push"].contains(style)
        case (90?, _), (180?, _): style == "Wipe"
        case (315?, _): style == "Glitter"
        case (nil, "None"?): style == "Fly"
        default: false
        }
        guard allowed else { throw MCPError("Di \(direction.int.map(String.init) ?? direction.name ?? "") does not work with S \(style)") }
    }

    static func targets(_ document: MCPDocument, _ input: MCPInput) throws -> [Int] {
        guard input.has("pages") || input.has("page") else { throw MCPError("pass page or pages") }
        return try document.pages(input)
    }

    static func pages(_ document: MCPDocument, _ indices: some Sequence<Int>, from start: Int = 0) -> JSON {
        guard let doc = document.model.editor?.doc else { return document.summary }
        return JSON.object(["document": .string(document.name), "pageCount": .integer(doc.pageCount)])
            .merging(MCPList.entries("pages", indices, from: start) { index in doc.page(at: index).map { page(index, $0) } })
    }

    static func page(_ index: Int, _ page: Page) -> JSON {
        let size = page.displaySize
        var out: [String: JSON] = [
            "page": .integer(index),
            "obj": .integer(page.num),
            "label": .string(page.doc.label(at: index) ?? String(index + 1)),
            "MediaBox": PDFValue.rect(page.mediaBox).plain,
            "CropBox": PDFValue.rect(page.cropBox).plain,
            "Rotate": .integer(page.rotation),
            "size": [.number(size.width), .number(size.height)],
            "Annots": .array(page.annots.map { .integer($0.num) })
        ]
        for key in keys.map(\.name) where out[key] == nil {
            if let value = page.dict[key] { out[key] = page.store.resolve(value).plain }
        }
        return .object(out)
    }
}
