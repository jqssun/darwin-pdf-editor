import CoreGraphics
import Foundation

struct Field: Hashable, Identifiable {
    struct Flags: OptionSet, Hashable {
        let rawValue: Int
        static let readOnly = Flags(rawValue: 1 << 0)
        static let required = Flags(rawValue: 1 << 1)
        static let noExport = Flags(rawValue: 1 << 2)
        static let multiline = Flags(rawValue: 1 << 12)
        static let password = Flags(rawValue: 1 << 13)
        static let noToggleToOff = Flags(rawValue: 1 << 14)
        static let radio = Flags(rawValue: 1 << 15)
        static let pushbutton = Flags(rawValue: 1 << 16)
        static let combo = Flags(rawValue: 1 << 17)
        static let edit = Flags(rawValue: 1 << 18)
        static let sort = Flags(rawValue: 1 << 19)
        static let fileSelect = Flags(rawValue: 1 << 20)
        static let multiSelect = Flags(rawValue: 1 << 21)
        static let doNotSpellCheck = Flags(rawValue: 1 << 22)
        static let doNotScroll = Flags(rawValue: 1 << 23)
        static let comb = Flags(rawValue: 1 << 24)
        static let radiosInUnison = Flags(rawValue: 1 << 25)
        static let richText = Flags(rawValue: 1 << 25)
        static let commitOnSelChange = Flags(rawValue: 1 << 26)

        static let drawn: Flags = [.multiline, .password, .comb]
    }

    let num: Int
    let doc: Doc

    static func == (lhs: Field, rhs: Field) -> Bool {
        lhs.num == rhs.num && lhs.doc === rhs.doc
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(num)
    }

    var id: Int {
        num
    }

    var store: PDFStore {
        doc.store
    }

    var ref: PDFValue {
        store.ref(num)
    }

    var dict: [String: PDFValue] {
        store.dict(ref)
    }

    func set(_ key: String, _ value: PDFValue?) {
        store.update(ref) { $0[key] = value }
    }

    func inherited(_ key: String) -> PDFValue? {
        var current: PDFValue? = ref
        var hops = 0
        while let node = current, hops < 64 {
            let info = store.dict(node)
            if let value = info[key] { return store.resolve(value) }
            current = info["Parent"]
            hops += 1
        }
        return ["DA", "Q", "DR"].contains(key) ? store.dict(doc.acroForm)[key].map(store.resolve) : nil
    }

    var parent: Field? {
        dict["Parent"]?.ref.map { Field(num: $0, doc: doc) }
    }

    var partialName: String? {
        store.resolve(dict["T"]).text
    }

    var name: String {
        var parts: [String] = []
        var current: Field? = self
        var hops = 0
        while let field = current, hops < 64 {
            if let part = field.partialName { parts.insert(part, at: 0) }
            current = field.parent
            hops += 1
        }
        return parts.joined(separator: ".")
    }

    var kids: [Field] {
        store.array(dict["Kids"]).compactMap { kid in
            store.dict(kid)["T"] != nil ? kid.ref.map { Field(num: $0, doc: doc) } : nil
        }
    }

    var widgets: [Annot] {
        if dict["Subtype"]?.name == "Widget" { return [Annot(num: num, doc: doc)] }
        return store.array(dict["Kids"]).compactMap { kid in
            store.dict(kid)["T"] == nil ? kid.ref.map { Annot(num: $0, doc: doc) } : nil
        }
    }

    var type: String? {
        inherited("FT")?.name
    }

    var flags: Flags {
        get { Flags(rawValue: inherited("Ff")?.int ?? 0) }
        nonmutating set {
            let node = named
            node.set("Ff", newValue.isEmpty && node.parent?.inherited("Ff") == nil ? nil : .int(newValue.rawValue))
        }
    }

    var isReadOnly: Bool {
        flags.contains(.readOnly)
    }

    var value: PDFValue? {
        get { inherited("V") }
        nonmutating set { named.set("V", newValue) }
    }

    var named: Field {
        var current = self
        var hops = 0
        while current.dict["T"] == nil, let parent = current.parent, hops < 64 {
            current = parent
            hops += 1
        }
        return current
    }

    var defaultValue: PDFValue? {
        get { inherited("DV") }
        nonmutating set { named.set("DV", newValue) }
    }

    var text: String? {
        guard let value else { return nil }
        if let text = value.text { return text }
        if case .stream = value, let data = try? store.decoded(value) { return PDFValue.string(data).text }
        if let name = value.name { return name }
        return value.array?.first.flatMap { store.resolve($0).text }
    }

    var options: [(export: String, display: String)] {
        get {
            store.array(dict["Opt"] ?? (type == "Btn" ? inherited("Opt") : nil)).map { item in
                let pair = store.resolve(item).array?.map { store.resolve($0).text ?? "" }
                if let pair, pair.count >= 2 { return (pair[0], pair[1]) }
                let single = store.resolve(item).text ?? ""
                return (single, single)
            }
        }
        nonmutating set {
            set("Opt", newValue.isEmpty ? nil : .array(newValue.map { pair in
                pair.export == pair.display ? .text(pair.display) : .array([.text(pair.export), .text(pair.display)])
            }))
        }
    }

    var selected: [Int] {
        get { (store.resolve(dict["I"]).array ?? []).compactMap { store.resolve($0).int } }
        nonmutating set { set("I", newValue.isEmpty ? nil : .array(newValue.sorted().map { .int($0) })) }
    }

    var topIndex: Int {
        store.resolve(dict["TI"]).int ?? 0
    }

    var maxLength: Int? {
        get { inherited("MaxLen")?.int }
        nonmutating set { set("MaxLen", newValue.map { .int($0) }) }
    }

    var alternateName: String? {
        get { store.resolve(dict["TU"]).text }
        nonmutating set { set("TU", newValue.map(PDFValue.text)) }
    }

    var defaultAppearance: String {
        get { inherited("DA")?.data.map { String(decoding: $0, as: UTF8.self) } ?? "" }
        nonmutating set { set("DA", .string(Data(newValue.utf8))) }
    }

    var quadding: Int {
        inherited("Q")?.int ?? 0
    }

    var actions: [String: PDFValue] {
        store.dict(dict["AA"])
    }

    var onStates: [String] {
        widgets.flatMap { $0.states.filter { $0 != "Off" } }
    }
}

extension Doc {
    var acroForm: PDFValue? {
        store.catalog["AcroForm"]
    }

    var fields: [Field] {
        var out: [Field] = []
        var seen: Set<Int> = []
        func visit(_ value: PDFValue, depth: Int) {
            guard depth < 64, let num = value.ref, seen.insert(num).inserted else { return }
            let field = Field(num: num, doc: self)
            let kids = field.kids
            if kids.isEmpty {
                out.append(field)
            } else {
                kids.forEach { visit($0.ref, depth: depth + 1) }
            }
        }
        store.array(store.dict(acroForm)["Fields"]).forEach { visit($0, depth: 0) }
        return out
    }

    func field(of widget: Annot) -> Field {
        widget.dict["T"] == nil && widget.dict["Parent"] != nil
            ? Field(num: widget.dict["Parent"]?.ref ?? widget.num, doc: self)
            : Field(num: widget.num, doc: self)
    }

    func updateForm(_ change: (inout [String: PDFValue]) -> Void) {
        if let ref = acroForm, ref.ref != nil {
            store.update(ref, change)
        } else if let root = store.root {
            store.update(root) { catalog in
                var form = store.dict(catalog["AcroForm"])
                if form["Fields"] == nil { form["Fields"] = .array([]) }
                change(&form)
                catalog["AcroForm"] = .dict(form)
            }
        }
    }

    @discardableResult
    func unlink(_ widget: Annot) -> Set<Int> {
        let field = widget.field
        let kind = field.kind
        let index = widget.kidIndex
        var gone: Set<Int> = []
        var node = widget.num
        var hops = 0
        while let parent = store.dict(store.ref(node))["Parent"]?.ref, hops < 64 {
            hops += 1
            let kids = store.array(store.dict(store.ref(parent))["Kids"]).filter { $0.ref != node }
            store.update(store.ref(parent)) { $0["Kids"] = .array(kids) }
            guard kids.isEmpty else { break }
            gone.insert(parent)
            node = parent
        }
        guard acroForm != nil else { return gone }
        let dropped = gone.union([widget.num])
        let form = store.dict(acroForm)
        func kept(_ key: String) -> [PDFValue] {
            store.array(form[key]).filter { !dropped.contains($0.ref ?? -1) }
        }
        let fields = kept("Fields"), order = kept("CO")
        if fields.count < store.array(form["Fields"]).count || order.count < store.array(form["CO"]).count {
            updateForm { form in
                form["Fields"] = .array(fields)
                if form["CO"] != nil { form["CO"] = .array(order) }
            }
        }
        if let index, field.isButton, !gone.contains(field.num) { _detach(widget, at: index, from: field) }
        if kind == .signature { updateSigFlags() }
        return gone
    }

    func names(under parent: Field?, except num: Int? = nil) -> Set<String> {
        let kin = parent.map { store.array($0.dict["Kids"]) } ?? store.array(store.dict(acroForm)["Fields"])
        return Set(kin.filter { $0.ref != num }.compactMap { store.resolve(store.dict($0)["T"]).text })
    }

    func renameReferences(from old: String, to new: String) {
        guard old != new else { return }
        let locks = Set(fields.compactMap { $0.dict["Lock"]?.ref })
        var lists: Set<Int> = []
        walk { num, value in
            if let renamed = _retarget(value, old, new, lock: locks.contains(num), lists: &lists) { store.set(num, renamed) }
        }
        for num in lists {
            if let value = store.object(num), let renamed = _list(value, old, new) { store.set(num, renamed) }
        }
    }

    private func _detach(_ widget: Annot, at index: Int, from field: Field) {
        let state = widget.onState
        let shared = field.widgets.contains { $0.onState == state }
        var renamed: [String: String] = [:]
        var options = store.array(field.inherited("Opt"))
        if options.indices.contains(index) {
            options.remove(at: index)
            field.set("Opt", .array(options))
            for (spot, kid) in field.widgets.enumerated().dropFirst(index) where kid.states.contains(String(spot + 1)) {
                renameState(of: kid, from: String(spot + 1), to: String(spot))
                renamed[String(spot + 1)] = String(spot)
            }
        }
        let named = field.named
        for key in ["V", "DV"] {
            guard let old = store.resolve(named.dict[key]).name else { continue }
            let new = old == state && !shared ? Field.off : renamed[old] ?? old
            if new != old { named.set(key, .name(new)) }
        }
    }

    func renameState(of widget: Annot, from old: String, to new: String) {
        widget.edit("AP") { appearance in
            for key in ["N", "D", "R"] {
                guard case var .dict(states) = store.resolve(appearance[key]), let form = states.removeValue(forKey: old) else { continue }
                states[new] = form
                appearance[key] = .dict(states)
            }
        }
        if widget.state == old { widget.state = new }
    }

    func updateSigFlags() {
        let flags = (fields.contains { $0.type == "Sig" } ? 1 : 0) | (isSigned ? 2 : 0)
        guard (store.resolve(store.dict(acroForm)["SigFlags"]).int ?? 0) != flags else { return }
        updateForm { $0["SigFlags"] = flags == 0 ? nil : .int(flags) }
    }

    private func _retarget(_ value: PDFValue, _ old: String, _ new: String, lock: Bool = false, lists: inout Set<Int>) -> PDFValue? {
        switch value {
        case let .array(items):
            return _mapped(items) { _retarget($0, old, new, lists: &lists) }
        case let .dict(entries):
            return _retarget(entries, old, new, lock: lock, lists: &lists).map(PDFValue.dict)
        case let .stream(entries, data):
            return _retarget(entries, old, new, lock: lock, lists: &lists).map { .stream($0, data) }
        default:
            return nil
        }
    }

    private func _retarget(
        _ entries: [String: PDFValue],
        _ old: String,
        _ new: String,
        lock: Bool,
        lists: inout Set<Int>
    ) -> [String: PDFValue]? {
        var out = entries
        var changed = false
        let action = store.resolve(entries["S"]).name
        let named = lock || ["ResetForm", "SubmitForm"].contains(action)
        for (key, item) in entries {
            let list = named && key == "Fields" || action == "Hide" && key == "T"
            if list, let num = item.ref {
                lists.insert(num)
                continue
            }
            let next = list ? _list(item, old, new) : _retarget(item, old, new, lock: key == "Lock", lists: &lists)
            guard let next else { continue }
            out[key] = next
            changed = true
        }
        return changed ? out : nil
    }

    private func _list(_ value: PDFValue, _ old: String, _ new: String) -> PDFValue? {
        guard case let .array(items) = value else { return _renamed(value, old, new) }
        return _mapped(items) { _renamed($0, old, new) }
    }

    private func _renamed(_ item: PDFValue, _ old: String, _ new: String) -> PDFValue? {
        guard item.ref == nil, let name = item.text, name == old || name.hasPrefix(old + ".") else { return nil }
        return .text(new + name.dropFirst(old.count))
    }

    private func _mapped(_ items: [PDFValue], _ change: (PDFValue) -> PDFValue?) -> PDFValue? {
        var changed = false
        let out = items.map { item in
            guard let next = change(item) else { return item }
            changed = true
            return next
        }
        return changed ? .array(out) : nil
    }
}

extension Set<String> {
    func unused(from start: Int = 1, _ make: (Int) -> String) -> String {
        var count = start
        while contains(make(count)) {
            count += 1
        }
        return make(count)
    }
}
