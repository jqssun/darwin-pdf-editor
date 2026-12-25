import Foundation

@MainActor
final class MCPField {
    let editor: DocumentEditor
    let field: Field
    let widgets: [Annot]
    let created: Bool
    let joined: Bool
    var alerts: [String] = []

    init(editor: DocumentEditor, field: Field, widgets: [Annot], created: Bool = false, joined: Bool = false) {
        self.editor = editor
        self.field = field
        self.widgets = widgets
        self.created = created
        self.joined = joined
    }
}

struct MCPFieldKind: Sendable {
    let type: String
    let about: String
    let flags: Field.Flags
    let flagList: String
    var value = ""
    var keys: [MCPKey] = []
    var extra: [String: JSON] = [:]

    static let common: Field.Flags = [.readOnly, .required, .noExport]

    func kind(_ input: MCPInput) throws -> FieldKind {
        let flags = Field.Flags(rawValue: try input.value("Ff", "an integer, an array of flag names or an object like {\"Required\": true}") { MCPFlags.field.value($0) } ?? 0)
        if type == "Btn", flags.isSuperset(of: [.radio, .pushbutton]) { throw MCPError("Ff cannot have both Radio and Pushbutton") }
        return FieldKind(type: type, flags: flags)!
    }
    static let fixed: Field.Flags = [.radio, .pushbutton, .combo]
    static let commonList = "ReadOnly, Required, NoExport"

    static let appearanceKeys = [
        MCPKey("BC", .color, "border"),
        MCPKey("BG", .color, "background"),
        MCPKey("CA", .text, "label of a push button, or the mark of the others: 4 check, l circle, 8 cross, u diamond, n square, H star")
    ]

    static let border = MCPAnnotKind.border(FieldBorder.allCases.map { ($0.rawValue, "\($0)") }, about: "border, its color is MK BC")

    static func appearance(caption: Bool) -> MCPKey {
        MCPKey("MK", .dict(appearanceKeys.filter { caption || $0.name != "CA" }), "")
    }

    static let triggers = [
        MCPKey("K", .text, "keystroke, event.rc = false rejects it"),
        MCPKey("F", .text, "format, set event.value to what should be displayed"),
        MCPKey("V", .text, "validate, event.rc = false rejects the value"),
        MCPKey("C", .text, "calculate, put the result in event.value")
    ] + ["E", "X", "D", "U", "Fo", "Bl", "PO", "PC", "PV", "PI"].map { MCPKey($0, .script, "") }

    static let actions = MCPKey("AA", .dict(triggers), "JavaScript by trigger, e.g. {\"C\": \"AFSimple_Calculate(\\\"PRD\\\", [\\\"a\\\", \\\"b\\\"]);\"} or {\"F\": \"AFDate_FormatEx(\\\"yyyy-mm-dd\\\");\", \"K\": \"AFDate_KeystrokeEx(\\\"yyyy-mm-dd\\\");\"}. All but K, F, V and C can also be an action (qpdf JSON)")

    static func convert(_ type: String) -> JSON {
        let ch = type == "Ch"
        return MCPSchema.string(
            "converts the \(ch ? "text field in obj to a choice" : "choice field in obj to a text") field. Name, place and look stay, " +
                (ch ? "the value only if it is in Opt. Add Ff Combo for a combo box" : "and the first selected option becomes the text"),
            oneOf: [type]
        )
    }

    static func parent(_ type: String) -> JSON {
        let radio = type == "Btn" ? " With a radio group the new button joins it and copies its look." : ""
        return MCPSchema.reference("parent field, by number or full name (created if there is none with that name). null = top level." + radio)
    }

    static let look = MCPKey("DA", .text, "font, size and color, e.g. /Helv 12 Tf 0 g. Size 0 (default) fits the widget. Fonts: Helv, TiRo (Times), Cour, Symb, ZaDb or from the form's DR")
    static let quadding = MCPKey("Q", .integer, "0 left, 1 center, 2 right")

    var allKeys: [MCPKey] {
        let value = type == "Sig" ? [] : [
            MCPKey("V", .text, value),
            MCPKey("DV", .text, "default value, see ResetForm")
        ]
        return [
            MCPKey("Rect", .rect, ""),
            MCPKey("T", .text, "partial name, no periods." + (type == "Btn" ? " Not the label, that is MK CA" : " Results have the full one")),
            MCPKey("TU", .text, "tooltip, also for screen readers"),
            MCPKey("Ff", .flags(MCPFlags.field.only(flags.rawValue, except: type == "Btn" ? "RichText" : "RadiosInUnison")), "flags: \(flagList)"),
            Self.actions,
            Self.border,
            MCPKey("F", .flags(.annot), "flags of the widget: \(MCPFlags.annot.list)")
        ] + value + keys
    }
}

extension MCPTool {
    static func field(_ kind: MCPFieldKind) -> MCPTool {
        upsert(MCPUpsert(
            name: kind.type,
            about: kind.about,
            noun: "\(kind.type) fields",
            added: FieldAuthoring.addName,
            changed: FieldAuthoring.changeName,
            keys: kind.allKeys,
            extra: kind.extra.merging(["Parent": MCPFieldKind.parent(kind.type)].merging(MCPField.variable.contains(kind.type) ? ["FT": MCPFieldKind.convert(kind.type)] : [:]) { $1 }) { $1 },
            required: ["Rect"],
            find: { document, num, input in try MCPField.find(num, type: kind.type, in: document, input) },
            named: { document, name in try MCPField.num(name, in: document.editor().doc) },
            create: { input, page, editor in
                try MCPField.unlocked(editor)
                let rect = try MCPField.rect(input)
                let group = kind.type == "Btn" ? MCPField.group(input, in: editor.doc) : nil
                let widget = try FieldAuthoring.add(group == nil ? kind.kind(input) : .radio, rect: rect, on: page, joining: group, editor: editor)
                if let group { try MCPField.copyStyle(of: group.num, to: widget, in: editor) }
                return MCPField(editor: editor, field: widget.field, widgets: [widget], created: true, joined: group != nil)
            },
            set: { keys, input, target in try target.update(kind, keys.map(\.name), input) },
            describe: { document, target in
                var out = document.describe(target.field)
                if !target.alerts.isEmpty { out["alerts"] = .array(target.alerts.map(JSON.string)) }
                return [.object(out)]
            }
        ))
    }
}

extension MCPField {
    static func unlocked(_ editor: DocumentEditor) throws {
        switch FieldAuthoring.lock(of: editor.doc) {
        case .xfa?: throw MCPError("this is an XFA form, its fields can only be filled in (AcroForm)")
        case .signed?: throw MCPError("the document is signed, its fields can only be filled in (AcroForm)")
        case nil: break
        }
    }

    static func find(_ num: Int, type: String, in document: MCPDocument, _ input: MCPInput) throws -> MCPField {
        let editor = try document.editor()
        try unlocked(editor)
        let target = try resolve(num, in: editor)
        let field = target.field
        let ft = try input.string("FT")
        if let ft, ft != type { throw MCPError("FT must be \(type)") }
        guard field.type == type || ft == type && convertible(field.type, type) else { throw mismatch(field, num, type) }
        if field.type != type, field.isSecret { throw MCPError("\(field.name) is a password field and cannot be converted") }
        try target.unfrozen("changed")
        return target
    }

    func unfrozen(_ verb: String) throws {
        if let frozen = widgets.first(where: \.isFrozen) { throw MCPError("\(field.name) cannot be \(verb), widget \(frozen.num) is locked or signed") }
    }

    static func resolve(_ num: Int, in editor: DocumentEditor) throws -> MCPField {
        let doc = editor.doc
        let fields = doc.fields
        if let field = fields.first(where: { $0.num == num }) {
            return MCPField(editor: editor, field: field, widgets: field.widgets)
        }
        let widget = Annot(num: num, doc: doc)
        guard doc.store.object(num) != nil, widget.isWidget, fields.contains(widget.field) else {
            throw MCPError("object \(num) is not a form field")
        }
        return MCPField(editor: editor, field: widget.field, widgets: [widget])
    }

    nonisolated static let variable: Set = ["Tx", "Ch"]

    static func convertible(_ from: String?, _ to: String) -> Bool {
        from.map { variable.contains($0) } == true && variable.contains(to)
    }

    static func mismatch(_ field: Field, _ num: Int, _ type: String) -> MCPError {
        let convert = convertible(field.type, type) ? " (FT \(type) converts it)" : ""
        return MCPError("object \(num) is a \(field.type ?? "untyped") field, not \(type)\(convert)")
    }

    func update(_ kind: MCPFieldKind, _ keys: [String], _ input: MCPInput) throws {
        let converting = !created && field.type != kind.type
        if converting { try _convert(to: kind, input) }
        let values = (field.value, field.defaultValue)
        try apply(keys + kind.extra.keys, input, flags: kind.flags, flagList: kind.flagList)
        if converting { _restore(values, unless: input) }
    }

    private func _convert(to kind: MCPFieldKind, _ input: MCPInput) throws {
        let type = kind.type
        let node = field.named
        node.set("FT", .name(type))
        field.flags = field.flags.intersection(MCPFieldKind.common.union(.doNotSpellCheck)).union(try kind.kind(input) == .combo ? [.combo] : [])
        for key in type == "Ch" ? ["MaxLen"] : ["Opt", "TI", "I"] { node.set(key, nil) }
        guard type == "Tx" else { return }
        if let first = field.store.resolve(field.value).array?.first { field.value = first }
        if let first = field.store.resolve(field.defaultValue).array?.first { field.defaultValue = first }
    }

    private func _restore(_ values: (PDFValue?, PDFValue?), unless input: MCPInput) {
        guard field.type == "Ch", !field.isEditableCombo else { return }
        field.flags = field.flags.subtracting(.doNotSpellCheck)
        if input.values["V"] == nil, field.value != values.0 { field.value = values.0 }
        if input.values["DV"] == nil, field.defaultValue != values.1 { field.defaultValue = values.1 }
        field.select(field.selection)
        field.selectDefault(field.defaultSelection)
    }

    static func copyStyle(of num: Int, to widget: Annot, in editor: DocumentEditor) throws {
        let source = try resolve(num, in: editor)
        guard let model = source.widgets.first else { throw MCPError("\(source.field.name) has no buttons") }
        for key in ["DA", "Q"] { widget[key] = model.dict[key] ?? source.field.inherited(key) }
        for key in ["BS", "F"] { widget[key] = model.dict[key].map { editor.store.resolve($0) } }
        var look = editor.store.dict(model.dict["MK"])
        look["R"] = editor.store.dict(widget.dict["MK"])["R"]
        widget["MK"] = look.isEmpty ? nil : .dict(look)
    }

    static func named(_ name: String, in doc: Doc) throws -> Field {
        guard let field = doc.fields.first(where: { $0.name == name }) else {
            throw MCPError("unknown field: \(name)")
        }
        return field
    }

    static func rect(_ input: MCPInput) throws -> CGRect {
        guard let rect = try input.rect("Rect"), rect.width > 0, rect.height > 0 else { throw MCPError("Rect must be [llx lly urx ury] and not empty") }
        return rect
    }

    static func num(_ name: String, in doc: Doc) throws -> Int {
        if let num = Int(name), !doc.fields.contains(where: { $0.name == name || $0.name.hasPrefix(name + ".") }) { return num }
        return try named(name, in: doc).num
    }

    static func group(_ input: MCPInput, in doc: Doc) -> Field? {
        guard let raw = input["Parent"], let num = raw.int ?? raw.string.flatMap({ try? MCPField.num($0, in: doc) }) else { return nil }
        let field = Field(num: num, doc: doc)
        return FieldAuthoring.joinable(field) ? field : nil
    }
}

extension MCPField {
    private static let order = ["T", "TU", "Rect", "F", "MK", "BS", "DA", "Q", "MaxLen", "Ff", "Opt", "export", "A", "AA", "Lock", "SV", "DV", "V"]

    func apply(_ keys: [String], _ input: MCPInput, flags: Field.Flags, flagList: String) throws {
        if !joined, let json = input.values["Parent"] { try _parent(json) }
        let wanted = Set(keys)
        for key in Self.order where wanted.contains(key) {
            guard let json = input.values[key] else { continue }
            try _apply(key, json, input, flags: flags, flagList: flagList)
        }
        guard created, field.isButton else { return }
        for widget in widgets {
            if let on = widget.onState { FieldAppearance.buildStates(widget, on: on) }
        }
    }

    private func _apply(_ key: String, _ json: JSON, _ input: MCPInput, flags: Field.Flags, flagList: String) throws {
        let store = field.store
        switch key {
        case "T":
            guard let name = json.string else { throw MCPError("T must be a string") }
            if let problem = FieldAuthoring.rename(field, to: name) { throw MCPError("T: \(problem)") }
        case "TU":
            guard json.isNull || json.string != nil else { throw MCPError("TU must be a string or null") }
            field.named.alternateName = json.string.flatMap { $0.isEmpty ? nil : $0 }
        case "Rect":
            let widget = try _single("Rect")
            AnnotationShape(widget).apply(to: widget, bounds: try MCPField.rect(input))
        case "MK":
            for widget in widgets { try MCPFieldKind.appearance(caption: field.type == "Btn").merge(json, into: widget) }
        case "F":
            for widget in widgets {
                guard let raw = MCPFlags.annot.value(json, current: widget.flags.rawValue) else { throw MCPError("F must be {\"Print\": true}, an array of names or an integer. Names: \(MCPFlags.annot.names.map(\.name).joined(separator: ", "))") }
                widget.flags = Annot.Flags(rawValue: raw)
            }
        case "BS":
            for widget in widgets { try MCPFieldKind.border.merge(json, into: widget) }
        case "Lock":
            guard let entries = try MCPFieldKind.signature.allKeys.first(where: { $0.name == "Lock" })?.value(json, in: store)?.dict else { return field.named.set("Lock", nil) }
            let action = entries["Action"]?.name
            guard action != nil else { throw MCPError("Lock needs Action") }
            if action != "All", entries["Fields"]?.array?.isEmpty != false { throw MCPError("Lock with Action \(action ?? "") needs Fields") }
            if let p = entries["P"]?.int, !(1 ... 3).contains(p) { throw MCPError("Lock P must be 1, 2 or 3") }
            field.named.set("Lock", store.add(.dict(entries.merging(["Type": .name("SigFieldLock")]) { $1 })))
        case "SV":
            guard !json.isNull else { return field.named.set("SV", nil) }
            guard let value = try PDFValue(json: json, in: store).dict else { throw MCPError("SV must be a dictionary (qpdf JSON)") }
            field.named.set("SV", store.add(.dict(value)))
        case "DA":
            guard let text = json.string, (try? ContentStream.ops(Data(text.utf8)))?.contains(where: { $0.name == "Tf" }) == true else {
                throw MCPError("DA must set a font, e.g. /Helv 12 Tf 0 g")
            }
            let look = DefaultAppearance(text)
            guard DefaultAppearance.standard[look.font] != nil || store.lookup(field.inherited("DR"), "Font", look.font) != .null else {
                throw MCPError("unknown font \(look.font) in DA (Helv, TiRo, Cour, Symb, ZaDb)")
            }
            for widget in widgets {
                widget.restyle { $0 = look }
            }
        case "A":
            let action = try json.isNull ? nil : MCPDest.action(json, in: store)
            let widget = try _single("A")
            widget["A"] = action
        case "Q":
            if let q = try input.quadding() { FieldAuthoring.setAlignment(field, q) }
        case "MaxLen":
            guard json.isNull || (json.int ?? 0) > 0 else { throw MCPError("MaxLen must be a positive integer or null") }
            FieldAuthoring.setMaxLength(field, json.int)
            editor.formFiller.protect(field)
        case "Ff":
            guard let raw = MCPFlags.field.value(json, current: field.flags.rawValue), raw >= 0 else { throw MCPError("Ff must be {\"Required\": true}, an array of names or an integer. Flags: \(flagList)") }
            try _flags(Field.Flags(rawValue: raw), allowed: flags, flagList: flagList)
        case "Opt":
            try _options(json)
        case "export":
            guard let text = json.string else { throw MCPError("export must be a string") }
            guard field.isButton else { throw MCPError("export is only for check boxes and radio buttons") }
            if let problem = FieldAuthoring.setExport(try _single("export"), to: text) { throw MCPError("export: \(problem)") }
        case "AA":
            try _actions(json)
        case "DV":
            try _default(json)
        case "V":
            try _value(json)
        default:
            break
        }
    }

    private func _parent(_ json: JSON) throws {
        let doc = editor.doc
        var name = json.string
        if let num = json.int ?? name.flatMap({ try? MCPField.num($0, in: doc) }) {
            name = Field(num: num, doc: doc).name
            if name?.isEmpty != false { throw MCPError("Parent \(num) is not a field") }
        } else if !json.isNull, name == nil {
            throw MCPError("Parent must be an object number, a full name or null")
        }
        if let problem = FieldAuthoring.move(field, under: name) { throw MCPError("Parent: \(problem)") }
    }

    private func _single(_ key: String) throws -> Annot {
        guard widgets.count == 1, let widget = widgets.first else {
            throw MCPError("\(field.name) has \(widgets.count) widgets, pass the obj of one to set \(key)")
        }
        return widget
    }

    private func _flags(_ wanted: Field.Flags, allowed: Field.Flags, flagList: String) throws {
        let stray = wanted.subtracting(allowed)
        guard stray.isEmpty else { throw MCPError("\(field.type ?? "") fields do not have \(Self._names(stray)) in Ff (\(flagList))") }
        let fixed = MCPFieldKind.fixed
        guard wanted.intersection(fixed) == field.flags.intersection(fixed) else {
            throw MCPError("Radio, Pushbutton and Combo cannot be changed later, an array has to keep the one that is set")
        }
        let changed = Self._split(wanted.symmetricDifference(field.flags).intersection(allowed))
        for flag in changed.sorted(by: { !wanted.contains($0) && wanted.contains($1) }) {
            FieldAuthoring.set(flag, wanted.contains(flag), of: field)
        }
        if field.kind == .text { editor.formFiller.protect(field) }
        let result = field.flags.intersection(allowed)
        guard result == wanted else {
            throw MCPError("invalid combination of flags. Comb needs MaxLen and excludes Multiline, Password and FileSelect. In a Ch, DoNotSpellCheck needs Edit")
        }
    }

    private func _actions(_ json: JSON) throws {
        let store = field.store, doc = editor.doc
        let entries = try MCPScripts.changes(json, triggers: MCPFieldKind.triggers.map(\.name), actions: store)
        if let bad = entries.first(where: { FormActions.fieldTriggers.contains($0.key) && $0.value.map { store.resolve($0).dict?["S"]?.name != "JavaScript" } == true }) {
            throw MCPError("AA \(bad.key) must be JavaScript")
        }
        for (trigger, action) in entries {
            for node in FormActions.fieldTriggers.contains(trigger) ? [field.ref] : widgets.map(\.ref) {
                store.update(node) { dict in dict["AA"] = MCPScripts.merged([trigger: action], into: store.dict(dict["AA"])) }
            }
            guard trigger == "C" else { continue }
            let order = store.array(store.dict(doc.acroForm)["CO"])
            let listed = order.contains { $0.ref == field.num }
            if action != nil, !listed { doc.updateForm { $0["CO"] = .array(order + [field.ref]) } }
            if action == nil, listed { doc.updateForm { $0["CO"] = order.count == 1 ? nil : .array(order.filter { $0.ref != field.num }) } }
        }
        editor.formFiller.reloadScripts()
        if entries["C"] != nil { alerts += editor.formFiller.unattended { editor.formFiller.scripts?.calculateNow() } }
        if entries["F"] != nil { FieldAppearance.refresh(field, text: editor.formFiller.shown(field)) }
    }

    private func _options(_ json: JSON) throws {
        guard field.type == "Ch" else { throw MCPError("Opt is only for Ch fields") }
        let wrong = MCPError("Opt must be an array of strings or [export, display] pairs")
        guard let items = json.isNull ? [] : json.array else { throw wrong }
        let options = try items.map { item -> (export: String, display: String) in
            if let text = item.string { return (text, text) }
            guard let pair = item.strings, pair.count == 2 else { throw wrong }
            return (pair[0], pair[1])
        }
        FieldAuthoring.setOptions(field, options)
    }

    private func _default(_ json: JSON) throws {
        if json.isNull { return field.defaultValue = nil }
        switch field.kind {
        case .list:
            field.selectDefault(try _indices(json))
        case .checkbox, .radio:
            field.defaultValue = .name(try _state(json))
        case .combo:
            let text = try _choice(json)
            field.defaultValue = .text(field.options.first { $0.display == text }?.export ?? text)
        case .text:
            guard let text = json.string else { throw MCPError("DV must be a string") }
            field.defaultValue = .text(field.normalized(text))
        case .push, .signature, nil:
            throw MCPError("\(field.name) has no value")
        }
    }

    private func _value(_ json: JSON) throws {
        let filler = editor.formFiller
        alerts += try filler.unattended {
            switch field.kind {
            case .list:
                filler.set(field, selection: json.isNull ? [] : try _indices(json), editor: editor)
            case .checkbox, .radio:
                filler.set(field, to: json.isNull ? Field.off : try _state(json), editor: editor)
            case .combo:
                filler.set(field, to: json.isNull ? "" : try _choice(json), editor: editor)
            case .text:
                guard json.isNull || json.string != nil else { throw MCPError("V must be a string") }
                filler.set(field, to: json.string ?? "", editor: editor)
            case .push, .signature, nil:
                throw MCPError("\(field.name) is a \(field.kind == .push ? "push button" : "signature field"), it has no value")
            }
        }
    }

    func fill(_ json: JSON) throws {
        guard !field.isReadOnly else {
            throw MCPError("\(field.name) is read-only, set V with \(field.type ?? "") instead")
        }
        try unfrozen("filled")
        try _value(json)
    }

    private func _state(_ json: JSON) throws -> String {
        let states = Array(Set(field.onStates)).sorted()
        guard let raw = json.string else { throw MCPError("\(field.name) takes one of \((states + [Field.off]).joined(separator: ", "))") }
        let state = raw.pdfName
        guard state == Field.off || states.contains(state) else {
            throw MCPError("\(field.name) has no \(state) (\((states + [Field.off]).joined(separator: ", ")))")
        }
        return state
    }

    private func _choice(_ json: JSON) throws -> String {
        guard let text = json.string else { throw MCPError("\(field.name) takes a string") }
        guard field.isEditableCombo || field.options.contains(where: { $0.export == text || $0.display == text }) else {
            throw MCPError("\(text) is not an option of \(field.name) (\(_listed)). Other text needs Ff Edit")
        }
        return text
    }

    private func _indices(_ json: JSON) throws -> [Int] {
        guard let items = json.string.map({ [$0] }) ?? json.strings else {
            throw MCPError("\(field.name) takes an option or an array of them")
        }
        let options = field.options
        let indices = try items.map { text in
            guard let index = options.firstIndex(where: { $0.export == text }) ?? options.firstIndex(where: { $0.display == text }) else {
                throw MCPError("\(text) is not an option of \(field.name) (\(_listed))")
            }
            return index
        }
        guard indices.count <= 1 || field.isMultiSelect else { throw MCPError("\(field.name) takes one option unless Ff has MultiSelect") }
        return indices
    }

    private var _listed: String {
        field.options.map(\.export).joined(separator: ", ")
    }

    private static func _split(_ flags: Field.Flags) -> [Field.Flags] {
        (0 ..< 32).map { Field.Flags(rawValue: 1 << $0) }.filter(flags.contains)
    }

    private static func _names(_ flags: Field.Flags) -> String {
        MCPFlags.field.names.filter { flags.rawValue & 1 << ($0.bit - 1) != 0 }.map(\.name).joined(separator: ", ")
    }
}

extension FormFiller {
    func unattended(_ body: () throws -> Void) rethrows -> [String] {
        guard let scripts else {
            try body()
            return []
        }
        var alerts: [String] = []
        let saved = scripts.present
        scripts.present = { alert in
            alerts.append(alert.message)
            return alert.fallback
        }
        defer { scripts.present = saved }
        try body()
        return alerts
    }
}

extension MCPDocument {
    func describe(_ field: Field) -> [String: JSON] {
        let store = field.store
        var out: [String: JSON] = ["document": .string(name), "obj": .integer(field.num), "T": .string(field.name)]
        if let page = field.widgets.lazy.compactMap({ $0.page?.index }).first { out["page"] = .integer(page) }
        if let type = field.type { out["FT"] = .string(type) }
        out["Ff"] = .integer(field.flags.rawValue)
        if field.type == "Sig" {
            for key in ["V", "Lock", "SV"] {
                if let value = field.named.dict[key] { out[key] = key == "V" ? value.plain : field.store.resolve(value).plain }
            }
        } else {
            for key in ["V", "DV"] {
                if let value = field.inherited(key) { out[key] = value.plain }
            }
        }
        if let length = field.maxLength { out["MaxLen"] = .integer(length) }
        let actions = MCPFieldKind.triggers.reduce(into: [String: JSON]()) { out, key in
            let node = FormActions.fieldTriggers.contains(key.name) ? field.dict : field.widgets.first?.dict ?? [:]
            if let action = store.dict(node["AA"])[key.name] { out[key.name] = FormActions.source(of: action, store).map(JSON.string) ?? store.resolve(action).plain }
        }
        if !actions.isEmpty { out["AA"] = .object(actions) }
        if let tip = field.named.alternateName { out["TU"] = .string(tip) }
        if field.type == "Ch" || field.isButton, case let options = field.options, !options.isEmpty {
            out["Opt"] = .array(options.map { $0.export == $0.display ? .string($0.export) : [.string($0.export), .string($0.display)] })
        }
        if field.type == "Ch" {
            if !field.selected.isEmpty { out["I"] = .array(field.selected.map(JSON.integer)) }
            if field.topIndex > 0 { out["TI"] = .integer(field.topIndex) }
        }
        if MCPField.variable.contains(field.type ?? "") { out["Q"] = .integer(field.quadding) }
        if field.type != "Sig", let look = field.inherited("DA") { out["DA"] = look.plain }
        out["widgets"] = .array(field.widgets.map { widget in
            var entry: [String: JSON] = ["obj": .integer(widget.num), "Rect": PDFValue.rect(widget.rect).plain]
            if let page = widget.page?.index { entry["page"] = .integer(page) }
            if let state = widget.state { entry["AS"] = .string(state) }
            if field.isButton { entry["export"] = .string(FieldAuthoring.export(of: widget)) }
            if let mk = widget.dict["MK"] { entry["MK"] = store.resolve(mk).plain }
            if let bs = widget.dict["BS"] { entry["BS"] = store.resolve(bs).plain }
            entry["F"] = .integer(widget.flags.rawValue)
            if let action = widget.dict["A"] { entry["A"] = store.resolve(action).plain }
            if widget.num != field.num, let look = widget.dict["DA"] { entry["DA"] = store.resolve(look).plain }
            return .object(entry)
        })
        return out
    }
}
