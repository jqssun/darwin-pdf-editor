import Foundation

extension MCPTool {
    static let forms = [acroForm, resetForm, field(.text), field(.button), field(.choice), field(.signature)]

    static let acroForm = MCPTool(
        name: "AcroForm",
        description: """
        Lists the form fields. Pass Fields to fill them in. Their scripts run, and the messages those would have shown are in \
        alerts. Read-only fields can be set with V in Tx, Btn or Ch. op delete removes the fields or widgets in obj.
        """,
        input: MCPSchema.object([
            "Fields": MCPSchema.array(
                MCPSchema.object([
                    "T": MCPSchema.string("full name, e.g. parent.child"),
                    "V": MCPSchema.any("Tx: text. Ch: an option (export value or display text) or an array of them. Btn: export of the button to turn on (see the list), or Off. null clears the field")
                ], required: ["T", "V"]),
                ""
            ),
            "FT": MCPSchema.string(oneOf: ["Btn", "Tx", "Ch", "Sig"]),
            "page": MCPSchema.integer(),
            "op": MCPSchema.string(oneOf: ["delete"]),
            "obj": MCPSchema.objects("fields to delete, by number or full name, or widgets (e.g. a single radio button)", named: true),
            "cursor": MCPSchema.cursor
        ])
    ) { document, input in
        let editor = try document.editor()
        if input.has("op") || input.has("Fields") { try input.refuseCursor() }
        if try input.string("op") == "delete" { return try _delete(document, editor, input) }
        guard let entries = try input.value("Fields", "an array of {T, V}", \.array) else { return try .json(_form(document, editor.doc, input)) }
        var filled: [MCPField] = []
        try document.perform(FormFiller.fillName) { editor in
            for entry in entries {
                guard let name = entry["T"]?.string, let value = entry["V"] else { throw MCPError("Fields must be an array of {T, V}") }
                let field = try MCPField.named(name, in: editor.doc)
                let target = MCPField(editor: editor, field: field, widgets: field.widgets)
                try target.fill(value)
                filled.append(target)
            }
        }
        let alerts = filled.flatMap(\.alerts)
        var out: [String: JSON] = ["document": .string(document.name), "Fields": .array(filled.map { .object(document.describe($0.field)) })]
        if !alerts.isEmpty { out["alerts"] = .array(alerts.map(JSON.string)) }
        return .json(.object(out))
    }

    static let resetForm = MCPTool(
        name: "ResetForm",
        description: """
        Sets all fields, or the ones in Fields, back to their default value (DV) or empties them if they have none. Placed \
        signature images are removed too. For a reset button in the document, make a push button (Btn) with A {"/S": \
        "/ResetForm"}.
        """,
        input: MCPSchema.object([
            "Fields": MCPSchema.array(["type": "string"], "full names (default: all). A parent includes the fields below it"),
            "Flags": MCPSchema.integer("1 = all except Fields")
        ])
    ) { document, input in
        let editor = try document.editor()
        let doc = editor.doc
        var action: [String: PDFValue] = [:]
        if let names = try input.value("Fields", "an array of full names", \.strings) {
            let known = doc.fields.map(\.name)
            if let unknown = names.first(where: { name in !known.contains { $0 == name || $0.hasPrefix(name + ".") } }) {
                throw MCPError("unknown field: \(unknown)")
            }
            action["Fields"] = .array(names.map(PDFValue.text))
        }
        if let flags = try input.int("Flags") { action["Flags"] = .int(flags) }
        let fields = doc.fields.filter { $0.kind != nil }
        let before = fields.map(document.describe)
        var alerts: [String] = []
        try document.perform(FormsSession.clearTitle) { editor in
            alerts = editor.formFiller.unattended { editor.formFiller.reset(editor: editor, action: action.isEmpty ? nil : action) }
        }
        let changed = zip(fields, before).map { (document.describe($0), $1) }.filter { $0 != $1 }.map(\.0)
        var out: [String: JSON] = ["document": .string(document.name), "Fields": .array(changed.map(JSON.object))]
        if !alerts.isEmpty { out["alerts"] = .array(alerts.map(JSON.string)) }
        return .json(.object(out))
    }

    @MainActor
    private static func _form(_ document: MCPDocument, _ doc: Doc, _ input: MCPInput) throws -> JSON {
        let store = doc.store
        let type = try input.string("FT"), page = try input.int("page")
        let fields = doc.fields.filter { $0.kind != nil && (type == nil || $0.type == type) && (page.map($0.pages.contains) ?? true) }
        var out: [String: JSON] = [
            "document": .string(document.name),
            "NeedAppearances": .bool(store.lookup(doc.acroForm, "NeedAppearances") == .bool(true))
        ]
        if let flags = store.lookup(doc.acroForm, "SigFlags").int { out["SigFlags"] = .integer(flags) }
        if doc.hasXFA { out["XFA"] = .bool(true) }
        return try .object(out.merging(MCPList.entries("Fields", fields, from: input.cursor()) { .object(document.describe($0)) }) { $1 })
    }

    @MainActor
    private static func _delete(_ document: MCPDocument, _ editor: DocumentEditor, _ input: MCPInput) throws -> MCPOutput {
        guard let nums = try document.objects(input, named: { try MCPField.num($0, in: editor.doc) }) else {
            throw MCPError("obj is missing")
        }
        try MCPField.unlocked(editor)
        let widgets = try nums.flatMap { num in
            let target = try MCPField.resolve(num, in: editor)
            try target.unfrozen("deleted")
            let placed = target.widgets.filter { $0.page != nil }
            guard !placed.isEmpty else { throw MCPError("\(target.field.name) is not on any page") }
            return placed
        }
        .reduce(into: [Annot]()) { list, widget in if !list.contains(where: { $0.num == widget.num }) { list.append(widget) } }
        let name = String(localized: "Delete")
        let deleted = widgets.map { JSON.object(["obj": .integer($0.num), "Subtype": .string($0.subtype)]) }
        try document.perform(name) { $0.remove(widgets, name: name) }
        return .json(["document": .string(document.name), "deleted": .array(deleted)])
    }
}

extension MCPFieldKind {
    static let text = MCPFieldKind(
        type: "Tx",
        about: "Text field.",
        flags: common.union([.multiline, .password, .fileSelect, .doNotSpellCheck, .doNotScroll, .comb, .richText]),
        flagList: commonList + ", Multiline, Password (never saves its value), FileSelect, DoNotSpellCheck, DoNotScroll, Comb (needs MaxLen), RichText",
        value: "the text, line breaks only with Multiline",
        keys: [MCPKey("MaxLen", .integer, ""), quadding, look, appearance(caption: false)]
    )

    static let button = MCPFieldKind(
        type: "Btn",
        about: """
        Check box, unless Ff has Radio or Pushbutton.

        Radio buttons that belong together are one field with several widgets. To add one, pass that field as Parent (Ff is not \
        needed). To change one, pass the obj of its widget. T, TU, Ff, V and DV are always for the whole group.
        """,
        flags: common.union([.noToggleToOff, .radio, .pushbutton, .radiosInUnison]),
        flagList: commonList + ", NoToggleToOff, Radio, Pushbutton, RadiosInUnison. Radio and Pushbutton cannot be changed later",
        value: "export value of the button that is on, or Off. Not for push buttons",
        keys: [look, appearance(caption: true), MCPKey("A", .value, "what a click does (qpdf JSON): {\"/S\": \"/ResetForm\"}, {\"/S\": \"/Named\", \"/N\": \"/NextPage\"}, {\"/S\": \"/JavaScript\", \"/JS\": \"u:app.alert('text');\"} or {\"/S\": \"/SubmitForm\", \"/F\": {\"/FS\": \"/URL\", \"/F\": \"u:mailto:user@example.com\"}, \"/Flags\": 256}. Submit formats: 0 FDF, 4 HTML, 32 XFDF, 256 PDF")],
        extra: [
            "export": MCPSchema.string("value of V when this button is on (default Yes, in a radio group Choice1, Choice2...)")
        ]
    )

    static let choice = MCPFieldKind(
        type: "Ch",
        about: "List box. With Ff Combo it is a combo box.",
        flags: common.union([.combo, .edit, .sort, .multiSelect, .doNotSpellCheck, .commitOnSelChange]),
        flagList: commonList + ", Combo, Edit, Sort, MultiSelect, DoNotSpellCheck, CommitOnSelChange. Combo cannot be changed later",
        value: "",
        keys: [quadding, look, appearance(caption: false)],
        extra: [
            "Opt": MCPSchema.array(MCPSchema.any("string or [export, display]"), ""),
            "V": MCPSchema.strings("selected option, export value or display text. Array with MultiSelect, free text with Edit"),
            "DV": MCPSchema.strings("default value, see ResetForm")
        ]
    )

    static let signature = MCPFieldKind(
        type: "Sig",
        about: "Signature field. Only the user can sign it.",
        flags: common,
        flagList: commonList,
        keys: [
            appearance(caption: false),
            MCPKey("Lock", .dict([
                MCPKey("Action", .name(["All", "Include", "Exclude"]), "Include = those in Fields, Exclude = all others"),
                MCPKey("Fields", .texts, "full names"),
                MCPKey("P", .integer, "allowed after signing: 1 = no changes, 2 = filling in and signing, 3 = also annotations")
            ]), "fields to lock when this one is signed. Replaces the whole Lock"),
            MCPKey("SV", .value, "seed values (qpdf JSON), e.g. {\"/Reasons\": [\"u:text\"], \"/Ff\": 8} to require that reason")
        ]
    )
}
