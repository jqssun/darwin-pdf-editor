import Foundation

extension MCPTool {
    static let annotations = [
        annotation(.text), annotation(.link), annotation(.freeText), annotation(.line),
        annotation(.square), annotation(.circle), annotation(.poly(.polygon)), annotation(.poly(.polyline)),
        annotation(.markup(.highlight)), annotation(.markup(.underline)), annotation(.markup(.squiggly)), annotation(.markup(.strikethrough)),
        annotation(.stamp), annotation(.ink), annotation(.caret), annotation(.fileAttachment), redact, annots
    ]

    static let redact: MCPTool = {
        let marks = MCPUpsert.annotation(.redact)
        let tool = upsert(marks)
        return MCPTool(name: tool.name, description: tool.description, input: tool.input) { document, input in
            guard try input.bool("apply") == true else { return try await tool.run(input) }
            let doc = try document.editor().doc
            guard !doc.isSigned else { throw MCPError("\(document.name) is signed, redacting would invalidate the signatures") }
            let marking = !input.has("obj") && ["text", "QuadPoints", "Rect"].contains(where: input.has)
            var applied: [Annot] = [], pages: [Int] = [], skipped: [Int] = []
            try document.perform(String(localized: "Redact")) { editor in
                if marking {
                    let made = try marks.make(input, in: document, editor: editor)
                    (applied, skipped) = (made.made.flatMap { $0 }, made.skipped)
                } else {
                    applied = try document.objects(input)?.map { try document.annot($0, subtype: "Redact") }
                        ?? document.pages(input).flatMap { doc.page(at: $0)?.annots.filter { $0.subtype == "Redact" } ?? [] }
                }
                guard !applied.isEmpty else { throw MCPError("there are no Redact annotations to apply") }
                pages = Set(applied.compactMap(\.page?.index)).sorted()
                guard try Redactor.apply(applied) > 0 else { throw MCPError("the Redact annotations do not cover anything") }
            }
            var out: [String: JSON] = [
                "document": .string(document.name),
                "applied": .array(applied.map { .integer($0.num) }),
                "pages": .array(pages.map { .integer($0) })
            ]
            if marking, input.has("pages") { out["skipped"] = .array(skipped.map { .integer($0) }) }
            return .json(.object(out))
        }
    }()

    static let annots = MCPTool(
        name: "Annots",
        description: """
        Lists annotations: all of them, or the ones in obj, on page or pages, or of a Subtype. Links and text markup include the \
        text they are on.

        \(MCPAnnotKind.shared.map(\.name).joined(separator: ", ")) can be changed on all the ones you picked, say to make every \
        highlight green. Keys a type does not have are skipped. Form widgets are left alone.

        op delete deletes them with their popups and replies. Without obj, Subtype, page or pages it deletes every annotation in \
        the document! Form widgets only go if you pass their obj or Subtype.

        op insert adds the dictionary in value to page, for types without a tool such as Watermark or Screen. They are invisible \
        without an AP.
        """,
        input: MCPSchema.object([
            "page": MCPSchema.page,
            "pages": MCPSchema.pages,
            "Subtype": ["anyOf": [["type": "string"], ["type": "array", "items": ["type": "string"]]], "description": "one or several, ignored with obj"],
            "op": MCPSchema.string(oneOf: ["delete", "insert"]),
            "value": MCPSchema.any("qpdf JSON for op insert, at least {\"/Subtype\": \"/Watermark\", \"/Rect\": [0, 0, 100, 100]}"),
            "obj": MCPSchema.objects("object numbers"),
            "cursor": MCPSchema.cursor
        ].merging(MCPAnnotKind.shared.properties) { $1 })
    ) { document, input in
        let sets = MCPAnnotKind.shared.contains { input.values[$0.name] != nil }
        if sets || input.has("op") { try input.refuseCursor() }
        if try input.string("op") == "insert" {
            let (_, page) = try document.page(input)
            let json = try input.required("value", "an annotation dictionary") { $0 }
            var made: Annot?
            let name = String(localized: "Add Annotation")
            try document.perform(name) { editor in
                guard case let .dict(entries) = try PDFValue(json: json, in: editor.store),
                      let subtype = entries["Subtype"]?.name, Annot.subtypes.contains(subtype), entries["Rect"]?.rect != nil else {
                    throw MCPError("value needs an annotation /Subtype and a /Rect")
                }
                let annot = Annot.make(subtype, rect: entries["Rect"]?.rect ?? .zero, in: editor.doc, author: MCPAnnotKind.author)
                annot.dict = annot.dict.merging(entries) { $1 }
                editor.add([annot], to: page, name: name)
                made = annot
            }
            return .json(made.map(document.describe) ?? .null)
        }
        let doc = try document.editor().doc
        let subtypes = try input.value("Subtype", "a Subtype or an array of them") { $0.string.map { [$0] } ?? $0.strings }.map { Set($0.map(\.pdfName)) }
        let found = { try document.pages(input).flatMap { doc.page(at: $0)?.annots ?? [] }.filter { subtypes?.contains($0.subtype) ?? true } }
        if let op = try input.string("op") {
            guard op == "delete" else { throw MCPError("unknown op \(op)") }
            let nums = try document.objects(input)
            let doomed = try nums.map { try $0.map { try document.annot($0) } } ?? found().filter { subtypes != nil || $0.subtype != "Widget" }
            let pages = Set(doomed.compactMap(\.page))
            let before = pages.flatMap(\.annots)
            let name = String(localized: "Delete")
            try document.perform(name) { $0.remove(doomed, name: name) }
            let left = Set(pages.flatMap(\.annots))
            return .json(["document": .string(document.name), "deleted": .array(before.filter { !left.contains($0) }.map { ["obj": .integer($0.num), "Subtype": .string($0.subtype)] })])
        }
        let listed = try document.objects(input).map { try $0.map { try document.annot($0) } } ?? found()
        if sets {
            guard input.has("obj") || subtypes != nil || input.has("page") || input.has("pages") else {
                throw MCPError("pass obj, Subtype, page or pages")
            }
            let chosen = listed.filter { $0.subtype != "Widget" && (input.has("obj") || $0.subtype != "Popup") }
            try document.perform(String(localized: "Change Properties")) { _ in
                for annot in chosen {
                    let keys = MCPAnnotKind.shared.filter { key in
                        (Annot.markups.contains(annot.subtype) || !["T", "Subj"].contains(key.name)) && (MCPAnnotKind.filled.contains(annot.subtype) || !["IC", "ca"].contains(key.name))
                    }
                    try MCPAnnotKind.set(keys, input, annot)
                }
            }
        }
        return try .json(.object(MCPList.entries("Annots", listed, from: input.cursor(), document.describe)))
    }
}

extension MCPAnnotKind {
    static let quads = MCPKey("QuadPoints", .numbers(nil), "8 numbers per quad, counterclockwise from the bottom left: [0, 0, 100, 0, 100, 10, 0, 10]")
    static let words = MCPSchema.string("phrase to look for, case-insensitive, only for new ones")
    static let lineEndings = ["Square", "Circle", "Diamond", "OpenArrow", "ClosedArrow", "None", "Butt", "ROpenArrow", "RClosedArrow", "Slash"]
    static let endings = MCPKey("LE", .names(lineEndings, 2), "start and end, e.g. [\"None\", \"OpenArrow\"]")
    private static let states = ["Marked": ["Marked", "Unmarked"], "Review": ["Accepted", "Rejected", "Cancelled", "Completed", "None"]]

    static let text = MCPAnnotKind(
        subtype: "Text",
        about: """
        Sticky note. point is the center of the icon, which is always 18 pt. With IRT it is a reply and point is optional. \
        Accepting or rejecting something is a reply as well: {"page": 0, "IRT": 1, "State": "Accepted", "StateModel": "Review"}.
        """,
        keys: [
            MCPKey("Name", .name(NoteIcon.allCases.map(\.rawValue)), "icon"),
            MCPKey("Open", .boolean, ""),
            MCPKey("State", .text, "Review: Accepted, Rejected, Cancelled, Completed, None. Marked: Marked, Unmarked"),
            MCPKey("StateModel", .text, "Review or Marked")
        ],
        extra: ["point": location],
        required: ["Rect", "point"],
        create: { input, page, editor in
            let reply = try input.has("Rect") || input.has("point") ? nil : input.int("IRT").map { Annot(num: $0, doc: editor.doc).rect }
            let at = try reply.map { CGPoint(x: $0.midX, y: $0.midY) } ?? spot(input)
            return try [Markup.Change(page: page, new: NoteTool.make(input.string("Contents") ?? "", at: at, params: settings(.note, input), on: page, in: editor.doc, author: author))]
        },
        set: { keys, input, annot in
            try MCPAnnotKind.set(keys, input, annot)
            if let open = try input.bool("Open"), let popup = annot.popup { popup.isOpen = open }
            if input.values["State"] != nil || input.values["StateModel"] != nil { try _state(annot) }
        }
    )

    @MainActor
    private static func _state(_ annot: Annot) throws {
        let state = annot.value("State").text, model = annot.value("StateModel").text
        guard state != nil || model != nil else { return }
        guard let model, let allowed = states[model] else { throw MCPError("StateModel must be Marked or Review") }
        if let state, !allowed.contains(state) { throw MCPError("State must be one of \(allowed.joined(separator: ", "))") }
    }

    static let link = MCPAnnotKind(
        subtype: "Link",
        about: "Clickable area that opens a Dest, a URI or an action (A). text links a phrase wherever it occurs on the page.",
        common: only(["Rect", "Contents", "F"]),
        keys: [quads, MCPKey("H", .name(["N", "I", "O", "P"]), "look when clicked: none, invert, outline, push")],
        extra: MCPDest.keys.merging(["text": words]) { $1 },
        required: ["Rect", "QuadPoints", "text"],
        create: { input, page, editor in
            guard let spans = try lines(input, on: page, editor: editor)?.map(\.lines) ?? input.rect("Rect").map({ [[$0]] }) else {
                throw MCPError("pass Rect, QuadPoints or text")
            }
            return spans.map { Markup.Change(page: page, new: LinkEditing.make($0.reduce(.null) { $0.union($1) }, lines: $0, in: editor.doc)) }
        },
        set: { keys, input, annot in
            try MCPAnnotKind.set(keys, input, annot)
            for (key, value) in try MCPDest.target(input, in: annot.doc) ?? [:] { annot[key] = value }
        }
    )

    static let freeText = MCPAnnotKind(
        subtype: "FreeText",
        about: """
        Text box, typewriter text or callout on top of the page. For text in the page itself see the Contents tool.

        With point (top left) the box fits the text. With Rect the text has to fit the box. Changing Contents, DA or Q later \
        resizes the box to the text. C is the border color, the text color is in DA.
        """,
        keys: [
            MCPKey("DA", .text, "font, size and color, e.g. \"/Helv 12 Tf 0 g\". Fonts: Helv, TiRo (Times), Cour. Always reads back as Helv, the real font is in DS"),
            MCPKey("Q", .integer, "0 left, 1 center, 2 right"),
            MCPKey("IT", .name(["FreeTextTypeWriter", "FreeTextCallout"]), "FreeTextTypeWriter for typewriter text. FreeTextCallout is set by CL"),
            interior("the box"),
            opacity,
            MCPKey("CL", .numbers(nil), "makes it a callout. Line from the tip to the box, [x1 y1 x2 y2] or with a bend [x1 y1 x2 y2 x3 y3]"),
            MCPKey("LE", .name(lineEndings), "tip of the callout line"),
            border
        ],
        extra: ["point": location],
        required: ["Contents"],
        create: { input, page, editor in
            guard let string = try input.string("Contents"), !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw MCPError("Contents is missing") }
            let kind: ToolKind = try input.string("IT")?.pdfName == "FreeTextTypeWriter" ? .typewriter : .text
            let params = try settings(kind, input)
            let text = try _freeText(input, base: params.attributes, string: string, in: editor.doc)
            let box: CGRect
            if let given = try input.rect("Rect") {
                let needed = FreeTextLayout.fit(text, typing: params.attributes, topLeft: CGPoint(x: given.minX, y: given.maxY), maxWidth: given.width).height
                guard needed <= given.height + 0.5 else {
                    throw MCPError("Rect is too small, the text needs a height of \(PDFValue.format(needed)) at this width")
                }
                box = given
            } else {
                guard let corner = try input.point("point") else { throw MCPError("pass point or Rect") }
                box = FreeTextLayout.fit(text, typing: params.attributes, topLeft: corner, maxWidth: page.cropBox.maxX - corner.x)
            }
            return [Markup.Change(page: page, new: TextBoxTool.make(text, rect: box, kind: kind, params: params, on: page, in: editor.doc, author: author))]
        },
        set: { keys, input, annot in
            let bundle = ["Contents", "DA", "Q"]
            if keys.contains(where: { $0.name == "Contents" }), bundle.contains(where: input.has) {
                let old = annot.attributedText
                let base = old.length > 0 ? old.attributes(at: 0, effectiveRange: nil) : annot.textAttributes
                let text = try _freeText(input, base: base, string: input.string("Contents") ?? old.string, in: annot.doc)
                annot.attributedText = text
                let box = annot.inner
                annot.inner = FreeTextLayout.fit(text, typing: base, topLeft: CGPoint(x: box.minX, y: box.maxY), maxWidth: (annot.page?.cropBox.maxX ?? box.maxX) - box.minX)
            }
            try MCPAnnotKind.set(keys.filter { !bundle.contains($0.name) && $0.name != "CL" }, input, annot)
            if let json = input.values["CL"] { try _callout(json, annot) }
        }
    )

    @MainActor
    private static func _callout(_ json: JSON, _ annot: Annot) throws {
        let box = annot.inner
        guard !json.isNull else {
            annot.callout = []
            annot["LE"] = nil
            if annot.intent == "FreeTextCallout" { annot.intent = nil }
            annot["RD"] = nil
            annot.rect = box
            return
        }
        guard let numbers = json.numbers, [4, 6].contains(numbers.count) else { throw MCPError("CL must have 4 or 6 numbers") }
        let points = [CGPoint](pdf: numbers)
        let reach = max(annot.borderWidth, 1) * 4
        let all = CGRect(bounding: points).insetBy(dx: -reach, dy: -reach).union(box)
        annot.intent = "FreeTextCallout"
        annot.callout = points
        if annot.stroke == nil { annot.stroke = RGBA(pdf: DefaultAppearance(annot.defaultAppearance ?? "").components) }
        if annot.borderWidth == 0 { annot.setBorder(width: 1) }
        annot.rect = all
        annot["RD"] = .numbers([box.minX - all.minX, all.maxY - box.maxY, all.maxX - box.maxX, box.minY - all.minY])
    }

    @MainActor
    private static func _freeText(_ input: MCPInput, base: TextAttributes, string: String, in doc: Doc) throws -> NSAttributedString {
        var attrs = base
        if let da = try input.string("DA") {
            attrs = DefaultAppearance(da).attributes(alignment: 0, resources: doc.store.lookup(doc.acroForm, "DR"), in: doc.store)
            attrs[.paragraphStyle] = base[.paragraphStyle]
        }
        if let q = try input.quadding() {
            attrs[.paragraphStyle] = RichText.paragraph(FreeTextLayout.quadding[q], in: attrs)
        }
        return NSAttributedString(string: string, attributes: attrs)
    }

    static let line = MCPAnnotKind(
        subtype: "Line",
        about: "Line or arrow. See Measure for distances.",
        keys: [
            MCPKey("L", .numbers(4), "[x1 y1 x2 y2]"),
            endings,
            interior("the line endings"),
            opacity,
            MCPKey("Cap", .boolean, "show Contents on the line"),
            MCPKey("CP", .name(["Inline", "Top"]), "caption in the line or above it"),
            MCPKey("CO", .numbers(2), "caption offset [horizontal vertical]"),
            MCPKey("LL", .number, "leader line length, positive to the left as seen from the start"),
            MCPKey("LLE", .number, "leader line extension"),
            MCPKey("LLO", .number, "leader line offset"),
            border
        ],
        required: ["L"]
    ) { input, page, editor in
        let (start, end) = try MCPAnnotKind.ends(input.numbers("L"))
        return try [Markup.Change(page: page, new: ShapeTool.make(.line, from: start, to: end, params: settings(.line, input), in: editor.doc, author: author))]
    }

    static let circle = MCPAnnotKind(
        subtype: "Circle",
        about: "Ellipse in Rect.",
        keys: [interior("the ellipse"), opacity, border, cloud, inset],
        required: ["Rect"]
    ) { input, page, _ in
        try [Markup.Change(page: page, new: shape(.ellipse, input, in: page.doc))]
    }

    static func poly(_ shape: ShapeKind) -> MCPAnnotKind {
        let closed = shape == .polygon
        return MCPAnnotKind(
            subtype: closed ? "Polygon" : "PolyLine",
            about: closed ? "Polygon. See Measure for areas." : "Open polyline. See Measure for perimeters.",
            keys: [
                MCPKey("Vertices", .numbers(nil), "[x1 y1 x2 y2 ...], at least \(closed ? 3 : 2) points"),
                border
            ] + (closed ? [interior("the polygon"), opacity, effect("cloudy border")] : [endings]),
            required: ["Vertices"]
        ) { input, page, editor in
            let points = try vertices(input.numbers("Vertices") ?? [], closed: closed)
            return try [Markup.Change(page: page, new: PolygonTool.make(shape, points, params: settings(shape.params, input), in: editor.doc, author: author))]
        }
    }

    static func markup(_ kind: ToolKind) -> MCPAnnotKind {
        MCPAnnotKind(
            subtype: kind.markup ?? "",
            about: "Marks a phrase wherever it occurs on the page (text), or the area in QuadPoints. Overlapping marks of the same color are merged and get a new obj.",
            keys: [quads],
            extra: ["text": words],
            required: ["QuadPoints", "text"]
        ) { input, page, editor in
            let params = try settings(kind, input)
            guard let spans = try lines(input, on: page, editor: editor) else { throw MCPError("pass QuadPoints or text") }
            return Markup.plan(kind, params: params, to: spans, on: page, author: author)
        }
    }

    static let stamp = MCPAnnotKind(
        subtype: "Stamp",
        about: "Rubber stamp. point centers it at its normal size, Rect scales it.",
        keys: [MCPKey("Name", .name(StampStyle.standard.map(\.name) + standardStamps), "default SBDraft")],
        extra: ["point": location],
        required: ["Rect", "point"],
        create: { input, page, _ in
            let annot = try StampTool.make(_style(input.string("Name") ?? "SBDraft"), in: page.doc, author: author)
            if let rect = try input.rect("Rect") {
                AnnotationShape(annot).apply(to: annot, bounds: rect)
            } else {
                try StampTool.center(annot, at: spot(input), on: page)
            }
            return [Markup.Change(page: page, new: annot)]
        },
        set: { keys, input, annot in
            if input.values["Name"]?.isNull == true { throw MCPError("Name cannot be null") }
            if let name = try input.string("Name") { try _style(name).write(to: annot) }
            try MCPAnnotKind.set(keys.filter { $0.name != "Name" }, input, annot)
        }
    )

    private static let standardNames = ["Approved", "Experimental", "NotApproved", "AsIs", "Expired", "NotForPublicRelease", "Confidential", "Final", "Sold", "Departmental", "ForComment", "TopSecret", "Draft", "ForPublicRelease"]
    private static let standardStamps = standardNames.filter { name in StampStyle.standard.contains { $0.name == "SB" + name } }

    private static func _style(_ name: String) throws -> StampStyle {
        let name = name.pdfName
        guard let style = StampStyle.standard.first(where: { $0.name == name || standardStamps.contains(name) && $0.name == "SB" + name }) else {
            throw MCPError("Name must be one of \((StampStyle.standard.map(\.name) + standardStamps).joined(separator: ", "))")
        }
        return style
    }

    static let ink = MCPAnnotKind(
        subtype: "Ink",
        about: "Freehand drawing.",
        keys: [
            MCPKey("InkList", .paths, "strokes, each [x1 y1 x2 y2 ...]"),
            border
        ],
        required: ["InkList"]
    ) { input, page, editor in
        let params = try settings(.pen, input)
        guard let paths = try strokes(input) else { throw MCPError("InkList is missing") }
        return [Markup.Change(page: page, new: PenTool.make(paths.map { $0.map { InkPoint(point: $0, width: params.width) } }, params: params, in: editor.doc, author: author))]
    }

    static let caret = MCPAnnotKind(
        subtype: "Caret",
        about: "Insertion mark, red by default.",
        keys: [
            MCPKey("RD", .numbers(4), "margins [left top right bottom] between Rect and the caret"),
            MCPKey("Sy", .name(["P", "None"]), "P adds a ¶")
        ],
        required: ["Rect"]
    ) { input, page, editor in
        guard let rect = try input.rect("Rect") else { throw MCPError("Rect is missing") }
        let annot = Annot.make("Caret", rect: rect, in: editor.doc, author: author)
        annot.stroke = .red
        return [Markup.Change(page: page, new: annot)]
    }

    static let fileAttachment = MCPAnnotKind(
        subtype: "FileAttachment",
        about: "File attached to a spot on the page, with an icon of 18 pt around point or as big as Rect. See EmbeddedFiles for attachments without an icon.",
        keys: [MCPKey("Name", .name(AttachmentIcon.allCases.map(\.rawValue)), "default PushPin")],
        extra: ["path": MCPSchema.string("file to attach, as last saved on disk"), "point": location],
        required: ["Rect", "point"],
        create: { input, page, editor in
            let file = try MCPDocument.embed(input.required("path", "a string", \.string), in: editor.doc)
            let annot = try Annot.make("FileAttachment", rect: input.rect("Rect") ?? NoteTool.noteRect(at: spot(input)), in: editor.doc, author: author)
            annot["FS"] = file.spec
            annot["Contents"] = .text(file.name)
            return [Markup.Change(page: page, new: annot)]
        },
        set: { keys, input, annot in
            try MCPAnnotKind.set(keys, input, annot)
            if let path = try input.string("path") { annot["FS"] = try MCPDocument.embed(path, in: annot.doc).spec }
        }
    )

    static let redact = MCPAnnotKind(
        subtype: "Redact",
        about: """
        Marks content for redaction, and apply removes it. One call can do both.

        text marks a phrase wherever it occurs on the pages you pass. Images are only removed with a Rect.

        apply also removes the marked words from the metadata, outline titles, attachment names and other annotations. It refuses \
        signed documents.
        """,
        common: only(["Rect", "Contents", "F", "C"]),
        keys: [
            quads,
            MCPKey("IC", .color, "[0, 0, 0] paints a black box, other colors do not work, the default is blank"),
            MCPKey("OverlayText", .text, "text on the box"),
            MCPKey("Repeat", .boolean, "repeat OverlayText to fill the box"),
            MCPKey("DA", .text, "font, size and color of OverlayText (default: as large as fits, white on a black box)"),
            MCPKey("Q", .integer, "OverlayText: 0 left, 1 center, 2 right")
        ],
        extra: ["text": words, "apply": MCPSchema.boolean("remove what is under the marks. With text, QuadPoints or Rect (and without obj) only the new marks are applied. Otherwise it applies existing ones as they are, those in obj, on page or pages, or all, and ignores other keys")],
        required: ["QuadPoints", "Rect", "text"],
        create: { input, page, editor in
            guard let spans = try lines(input, on: page, editor: editor) ?? input.rect("Rect").map({ [(lines: [$0], turn: 0)] }) else {
                throw MCPError("pass QuadPoints, Rect or text")
            }
            let quads = input.has("text") || input.has("QuadPoints")
            return spans.map { span in
                let annot = Annot.make("Redact", rect: span.lines.reduce(.null) { $0.union($1) }, in: editor.doc, author: author)
                if quads { annot.quads = span.lines.map { Quad($0, turn: span.turn) } }
                return Markup.Change(page: page, new: annot)
            }
        },
        set: { keys, input, annot in
            if let fill = input["IC"]?.numbers, !fill.isEmpty, fill != [0, 0, 0] {
                throw MCPError("IC must be [0, 0, 0] or []")
            }
            try MCPAnnotKind.set(keys, input, annot)
            if annot.value("OverlayText") != .null, annot.value("DA") == .null {
                annot["DA"] = .text(annot.value("IC").array?.isEmpty == false ? "/Helv 0 Tf 1 g" : "/Helv 0 Tf 0 g")
            }
        }
    )
}
