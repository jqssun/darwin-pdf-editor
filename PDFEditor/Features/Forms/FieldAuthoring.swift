import CoreGraphics
import Foundation

extension FieldKind {
    var stem: String {
        switch self {
        case .text: "Text"
        case .checkbox: "Check Box"
        case .radio: "Group"
        case .combo: "Combo Box"
        case .list: "List Box"
        case .push: "Button"
        case .signature: "Signature"
        }
    }

    var size: CGSize {
        switch self {
        case .text, .combo: CGSize(width: 144, height: 22)
        case .checkbox, .radio: CGSize(width: 14, height: 14)
        case .list: CGSize(width: 144, height: 66)
        case .push: CGSize(width: 72, height: 24)
        case .signature: CGSize(width: 144, height: 36)
        }
    }

    var type: String {
        switch self {
        case .text: "Tx"
        case .checkbox, .radio, .push: "Btn"
        case .combo, .list: "Ch"
        case .signature: "Sig"
        }
    }

    var flags: Field.Flags {
        switch self {
        case .radio: .radio
        case .push: .pushbutton
        case .combo: .combo
        default: []
        }
    }
}

enum FieldLock {
    case xfa, signed
}

enum FieldBorder: String, CaseIterable {
    case solid = "S", dashed = "D", beveled = "B", inset = "I", underline = "U"

    var title: String {
        switch self {
        case .solid: String(localized: "Solid")
        case .dashed: String(localized: "Dashed")
        case .beveled: String(localized: "Beveled")
        case .inset: String(localized: "Inset")
        case .underline: String(localized: "Underline")
        }
    }
}

@MainActor
enum FieldAuthoring {
    nonisolated static var addName: String {
        String(localized: "Add Field")
    }

    nonisolated static var changeName: String {
        String(localized: "Change Field")
    }

    static func lock(of doc: Doc) -> FieldLock? {
        doc.hasXFA ? .xfa : doc.isSigned ? .signed : nil
    }

    @discardableResult
    static func joinable(_ group: Field) -> Bool {
        group.kind == .radio && group.num != group.widgets.first?.num && group.doc.fields.contains(group)
    }

    static func add(_ kind: FieldKind, rect: CGRect, on page: Page, joining group: Field? = nil, editor: DocumentEditor) -> Annot {
        editor.perform(addName) {
            let widget = make(kind, rect: rect, on: page, joining: group)
            editor.add([widget], to: page, name: addName)
            return widget
        }
    }

    static func make(_ kind: FieldKind, rect: CGRect, on page: Page, joining group: Field? = nil) -> Annot {
        let doc = page.doc
        let store = doc.store
        let widget = Annot.make("Widget", rect: rect, in: doc)
        widget.setBorder(width: 1)
        var mk: [String: PDFValue] = ["BC": .array([.int(0)])]
        if page.rotation != 0 { mk["R"] = .int(page.rotation) }
        if let glyph = kind.glyph { mk["CA"] = .text(glyph) }
        switch kind {
        case .checkbox: mk["BG"] = .array([.int(1)])
        case .push:
            mk["BG"] = .array([.real(0.75)])
            mk["CA"] = .text(String(localized: "Button", comment: "Default push button caption"))
        default: break
        }
        widget["MK"] = .dict(mk)
        if let group, joinable(group) {
            _join(widget, to: group)
            return widget
        }
        var entries: [String: PDFValue] = ["FT": .name(kind.type), "T": .text(doc.names(under: nil).unused { kind.stem + String($0) })]
        if kind == .radio {
            entries["Kids"] = .array([widget.ref])
            widget["Parent"] = store.add(.dict(entries))
        } else {
            store.update(widget.ref) { $0.merge(entries) { $1 } }
        }
        let field = widget.field
        if !kind.flags.isEmpty { field.flags = kind.flags }
        if kind != .signature {
            var look = DefaultAppearance("")
            if kind.glyph != nil { look.font = FieldAppearance.dingbat }
            field.defaultAppearance = look.string
        }
        doc.updateForm { $0["Fields"] = .array(store.array($0["Fields"]) + [field.ref]) }
        switch kind {
        case .checkbox: FieldAppearance.buildStates(widget, on: "Yes")
        case .radio: FieldAppearance.buildStates(widget, on: "Choice1")
        case .signature: doc.updateSigFlags()
        default: break
        }
        return widget
    }

    static func rename(_ field: Field, to text: String) -> String? {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let node = field.named
        guard !name.isEmpty else { return String(localized: "Enter a name.") }
        guard !name.contains(".") else { return String(localized: "Names can't contain periods.") }
        guard name != node.partialName else { return nil }
        guard !field.doc.names(under: node.parent, except: node.num).contains(name) else {
            return String(localized: "Another field already has this name.")
        }
        let old = node.name
        node.set("T", .text(name))
        field.doc.renameReferences(from: old, to: node.name)
        return nil
    }

    static func move(_ field: Field, under name: String?) -> String? {
        let doc = field.doc, store = doc.store
        let node = field.named
        var parent: Field?
        if let name {
            if let found = _groups(in: doc).first(where: { $0.name == name }) {
                parent = found
            } else {
                guard !name.contains("."), !doc.names(under: nil).contains(name), let made = store.add(.dict(["T": .text(name), "Kids": .array([])])).ref else {
                    return String(localized: "\(name) is not a field group.")
                }
                doc.updateForm { $0["Fields"] = .array(store.array($0["Fields"]) + [store.ref(made)]) }
                parent = Field(num: made, doc: doc)
            }
        }
        var ancestor = parent
        while let current = ancestor {
            if current.num == node.num { return String(localized: "A field can't go inside itself.") }
            ancestor = current.parent
        }
        guard node.parent?.num != parent?.num else { return nil }
        guard let part = node.partialName, !doc.names(under: parent).contains(part) else { return String(localized: "Another field already has this name.") }
        let old = node.name
        if let current = node.parent {
            store.update(current.ref) { $0["Kids"] = .array(store.array($0["Kids"]).filter { $0.ref != node.num }) }
        } else {
            doc.updateForm { $0["Fields"] = .array(store.array($0["Fields"]).filter { $0.ref != node.num }) }
        }
        if let parent {
            store.update(parent.ref) { $0["Kids"] = .array(store.array($0["Kids"]) + [node.ref]) }
        } else {
            doc.updateForm { $0["Fields"] = .array(store.array($0["Fields"]) + [node.ref]) }
        }
        node.set("Parent", parent?.ref)
        doc.renameReferences(from: old, to: node.name)
        return nil
    }

    private static func _groups(in doc: Doc) -> [Field] {
        let terminal = Set(doc.fields)
        var out: [Field] = []
        var queue = doc.store.array(doc.store.dict(doc.acroForm)["Fields"]).compactMap(\.ref).map { Field(num: $0, doc: doc) }
        while let next = queue.popLast(), out.count < 4096 {
            guard next.partialName != nil, !terminal.contains(next) else { continue }
            out.append(next)
            queue += next.kids
        }
        return out
    }

    static func export(of widget: Annot) -> String {
        let field = widget.field
        if let index = widget.kidIndex, let entry = field.store.array(field.inherited("Opt")).dropFirst(index).first {
            return field.store.resolve(entry).text ?? ""
        }
        return widget.onState?.nameText ?? ""
    }

    static func setExport(_ widget: Annot, to text: String) -> String? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value != Field.off else { return String(localized: "Enter a value other than Off.") }
        let field = widget.field
        let store = field.store
        if let index = widget.kidIndex, case var options = store.array(field.inherited("Opt")), options.indices.contains(index) {
            options[index] = .text(value)
            field.set("Opt", .array(options))
            return nil
        }
        let name = value.nameBytes
        guard let old = widget.onState, old != name else { return nil }
        let others = field.widgets.filter { $0 != widget }
        if field.kind == .radio, !field.flags.contains(.radiosInUnison), others.contains(where: { $0.onState == name }) {
            return String(localized: "Another button in this group has this value.")
        }
        field.doc.renameState(of: widget, from: old, to: name)
        if !others.contains(where: { $0.onState == old }) {
            for key in ["V", "DV"] where store.resolve(field.named.dict[key]).name == old {
                field.named.set(key, .name(name))
            }
        }
        let on = field.value?.name == name
        for kid in field.widgets where kid.onState == name && kid.isOn != on {
            kid.state = on ? name : Field.off
        }
        return nil
    }

    private static func _join(_ widget: Annot, to group: Field) {
        let store = group.store
        let kids = group.widgets
        let options = store.array(group.inherited("Opt"))
        let export = Set(group.onStates + options.compactMap { store.resolve($0).text }).unused { "Choice\($0)" }
        let indexed = kids.enumerated().allSatisfy { $0.element.onState == String($0.offset) }
        widget["Parent"] = group.ref
        group.set("Kids", .array(store.array(group.dict["Kids"]) + [widget.ref]))
        if !options.isEmpty { group.set("Opt", .array(options + [.text(export)])) }
        FieldAppearance.buildStates(widget, on: indexed ? String(kids.count) : export)
    }
}

extension FieldAuthoring {
    static func set(_ flag: Field.Flags, _ on: Bool, of field: Field) {
        guard flag != .comb || !on || field.maxLength != nil else { return }
        var flags = field.flags
        if on { flags.insert(flag) } else { flags.remove(flag) }
        switch flag {
        case .comb where on: flags.subtract([.multiline, .password, .fileSelect])
        case .multiline where on, .password where on, .fileSelect where on: flags.remove(.comb)
        case .edit where !on: flags.remove(.doNotSpellCheck)
        default: break
        }
        if flags != field.flags { field.flags = flags }
        if flag == .multiline || flag == .comb { _refill(field) }
        if flag == .multiSelect || flag == .edit && !on { _reselect(field) }
    }

    static func setMaxLength(_ field: Field, _ length: Int?) {
        let length = length.flatMap { $0 > 0 ? $0 : nil }
        if field.maxLength != length { field.maxLength = length }
        if length == nil { set(.comb, false, of: field) }
        _refill(field)
    }

    static func setAlignment(_ field: Field, _ quadding: Int) {
        let node = field.named
        let fallback = (node.parent?.inherited("Q") ?? field.store.lookup(field.doc.acroForm, "Q")).int ?? 0
        node.set("Q", quadding == fallback ? nil : .int(quadding))
        for widget in field.widgets where widget.num != node.num && widget.dict["Q"] != nil {
            widget["Q"] = nil
        }
    }

    static func setOptions(_ field: Field, _ options: [(export: String, display: String)], renamed: [String: String] = [:]) {
        var options = options
        if field.flags.contains(.sort) { options.sort { $0.display.localizedStandardCompare($1.display) == .orderedAscending } }
        let before = field.options
        let rows = { (indices: [Int]) in indices.map { (export: renamed[before[$0].export] ?? before[$0].export, display: before[$0].display) } }
        let picked = rows(field.selection), defaults = rows(field.defaultSelection)
        let typed = field.string, typedDefault = field.defaultString
        field.options = options
        if field.isEditableCombo {
            if let new = renamed[typed] { field.value = .text(new) }
            if let new = renamed[typedDefault] { field.defaultValue = .text(new) }
        } else {
            let spots = { (rows: [(export: String, display: String)]) in
                rows.compactMap { row in options.firstIndex { $0 == row } ?? options.firstIndex { $0.export == row.export } }
            }
            field.select(spots(picked))
            field.selectDefault(spots(defaults))
        }
        if field.topIndex >= options.count { field.set("TI", options.count > 1 ? .int(options.count - 1) : nil) }
    }

    static func addOption(_ field: Field, _ text: String) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        setOptions(field, field.options + [(value, value)])
    }

    static func setOption(_ field: Field, at index: Int, display: String? = nil, export: String? = nil) {
        var options = field.options
        guard options.indices.contains(index) else { return }
        let old = options[index]
        let shown = display.map { $0.isEmpty ? old.display : $0 } ?? old.display
        let value = export.map { $0.isEmpty ? shown : $0 } ?? (old.export == old.display ? shown : old.export)
        options[index] = (value, shown)
        setOptions(field, options, renamed: value == old.export ? [:] : [old.export: value])
    }

    static func removeOption(_ field: Field, at index: Int) {
        var options = field.options
        guard options.indices.contains(index) else { return }
        options.remove(at: index)
        setOptions(field, options)
    }

    private static func _refill(_ field: Field) {
        guard field.kind == .text, !field.isSecret, field.value != nil else { return }
        field.fill(field.string)
    }

    private static func _reselect(_ field: Field) {
        field.select(field.selection)
        field.selectDefault(field.defaultSelection)
    }
}

enum FieldAction: Hashable {
    case nothing, reset, submit(Submission), importData(String), other(String)

    enum Kind: CaseIterable {
        case nothing, reset, submit, importData

        var title: String {
            switch self {
            case .nothing: String(localized: "None")
            case .reset: String(localized: "Reset Form")
            case .submit: String(localized: "Submit Form")
            case .importData: String(localized: "Import Data")
            }
        }
    }

    var kind: Kind? {
        switch self {
        case .nothing: .nothing
        case .reset: .reset
        case .submit: .submit
        case .importData: .importData
        case .other: nil
        }
    }

    var target: String? {
        switch self {
        case let .submit(submission): submission.url
        case let .importData(path): path
        default: nil
        }
    }
}

struct Submission: Hashable {
    enum Format: CaseIterable {
        case fdf, html, xfdf, pdf

        init(flags: Int) {
            self = flags & 256 != 0 ? .pdf : flags & 32 != 0 ? .xfdf : flags & 4 != 0 ? .html : .fdf
        }

        var bit: Int {
            switch self {
            case .fdf: 0
            case .html: 4
            case .xfdf: 32
            case .pdf: 256
            }
        }

        var title: String {
            switch self {
            case .fdf: "FDF"
            case .html: "HTML"
            case .xfdf: "XFDF"
            case .pdf: "PDF"
            }
        }
    }

    var url = ""
    var format = Format.fdf
    var includesEmpty = false
    var usesGet = false

    func flags(keeping old: Int) -> Int {
        guard format != .pdf else { return 256 }
        var flags = old & 0x2FFF & ~(2 | 4 | 8 | 32 | 256)
        flags |= format.bit | (includesEmpty ? 2 : 0)
        if format == .html {
            flags |= usesGet ? 8 : 0
        } else {
            flags &= ~16
        }
        if format != .fdf { flags &= ~(64 | 128 | 1024 | 2048 | 8192) }
        return flags
    }
}

extension FieldAuthoring {
    static func action(of widget: Annot) -> FieldAction {
        let store = widget.store
        let info = store.dict(widget.dict["A"])
        guard info["Next"] == nil else { return .other(_chain(info, store).joined(separator: ", ")) }
        switch store.resolve(info["S"]).name {
        case nil: return .nothing
        case "ResetForm": return .reset
        case "ImportData": return .importData(_file(info["F"], store))
        case "SubmitForm":
            let flags = store.resolve(info["Flags"]).int ?? 0
            return .submit(Submission(
                url: _file(info["F"], store),
                format: .init(flags: flags),
                includesEmpty: flags & 2 != 0,
                usesGet: flags & 8 != 0
            ))
        case let other?: return .other(other)
        }
    }

    @discardableResult
    static func setAction(_ widget: Annot, _ action: FieldAction) -> String? {
        let store = widget.store
        let name: String
        switch action {
        case .nothing:
            widget["A"] = nil
            return nil
        case .other: return nil
        case .reset: name = "ResetForm"
        case .submit: name = "SubmitForm"
        case .importData: name = "ImportData"
        }
        let old = store.dict(widget.dict["A"])
        var entries = store.resolve(old["S"]).name == name ? old : [:]
        entries["Type"] = .name("Action")
        entries["S"] = .name(name)
        entries["Next"] = nil
        switch action {
        case let .submit(submission):
            guard let url = URL(string: submission.url.trimmingCharacters(in: .whitespacesAndNewlines))?.absoluteString else {
                return String(localized: "Enter a valid URL.")
            }
            entries["F"] = .dict(["Type": .name("Filespec"), "FS": .name("URL"), "F": .string(Data(url.utf8)), "UF": .text(url)])
            let flags = submission.flags(keeping: store.resolve(entries["Flags"]).int ?? 0)
            entries["Flags"] = flags == 0 ? nil : .int(flags)
        case let .importData(path):
            guard !path.isEmpty else { return String(localized: "Choose a file.") }
            entries["F"] = .dict(["Type": .name("Filespec"), "F": .string(Data(path.utf8)), "UF": .text(path)])
        default:
            break
        }
        widget["A"] = .dict(entries)
        return nil
    }

    static func path(of file: URL, from pdf: URL?) -> String {
        #if os(iOS)
            return file.lastPathComponent
        #else
            let target = file.standardizedFileURL.path
            guard let folder = pdf?.deletingLastPathComponent().standardizedFileURL.path,
                  target.hasPrefix(folder + "/") else { return target }
            return String(target.dropFirst(folder.count + 1))
        #endif
    }

    private static func _file(_ value: PDFValue?, _ store: PDFStore) -> String {
        let spec = store.resolve(value)
        guard spec.dict != nil else { return spec.text ?? "" }
        return store.resolve(spec["UF"]).text ?? store.resolve(spec["F"]).text ?? ""
    }

    private static func _chain(_ first: [String: PDFValue], _ store: PDFStore) -> [String] {
        var names: [String] = []
        var queue: [PDFValue?] = [.dict(first)]
        var steps = 0
        while !queue.isEmpty, steps < 32 {
            steps += 1
            let item = store.resolve(queue.removeFirst())
            if let items = item.array {
                queue = items + queue
            } else if let info = item.dict {
                names.append(store.resolve(info["S"]).name ?? "")
                queue.insert(info["Next"], at: 0)
            }
        }
        return names
    }
}
