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
        inherited("DV")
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
}
