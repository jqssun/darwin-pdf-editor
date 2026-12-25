import Foundation

enum FieldKind {
    case text, checkbox, radio, push, combo, list, signature

    init?(type: String?, flags: Field.Flags) {
        switch type {
        case "Tx": self = .text
        case "Ch": self = flags.contains(.combo) ? .combo : .list
        case "Sig": self = .signature
        case "Btn": self = flags.contains(.pushbutton) ? .push : flags.contains(.radio) ? .radio : .checkbox
        default: return nil
        }
    }

    var actsOnRelease: Bool {
        self == .checkbox || self == .radio || self == .push
    }

    var glyph: String? {
        switch self {
        case .checkbox: "4"
        case .radio: "l"
        default: nil
        }
    }
}

extension Field {
    static let off = "Off"

    var kind: FieldKind? {
        FieldKind(type: type, flags: flags)
    }

    var isButton: Bool {
        kind == .checkbox || kind == .radio
    }

    var isSecret: Bool {
        kind == .text && flags.contains(.password)
    }

    var isEditableCombo: Bool {
        kind == .combo && flags.contains(.edit)
    }

    var isMultiSelect: Bool {
        flags.contains(.multiSelect)
    }

    var pages: [Int] {
        Array(Set(widgets.compactMap { $0.page?.index }))
    }

    var string: String {
        isButton ? widgets.first(where: \.isOn)?.state ?? Self.off : _string(value)
    }

    var defaultString: String {
        isButton ? defaultValue?.name ?? Self.off : _string(defaultValue)
    }

    func normalized(_ value: String) -> String {
        guard kind == .text else { return value }
        let text = flags.contains(.multiline) ? value : value.replacingOccurrences(of: "\r\n|\r|\n", with: " ", options: .regularExpression)
        return (maxLength ?? 0) > 0 ? String(text.prefix(maxLength ?? 0)) : text
    }

    func fill(_ text: String) {
        switch kind {
        case .checkbox, .radio:
            set(states: states(for: text))
        case .list:
            select(_index(of: text).map { [$0] } ?? [])
        case .text, .combo:
            // v holds export value instead of display text
            let new = kind == .combo ? options.first { $0.display == text }?.export ?? text : normalized(text)
            if isSecret {
                if value != nil { value = nil }
            } else if value?.text != new {
                value = .text(new)
            }
            _enrich(new)
        case .push, .signature, nil:
            break
        }
    }

    var states: [Bool] {
        widgets.map(\.isOn)
    }

    func states(for value: String) -> [Bool] {
        widgets.map { $0.onState == value }
    }

    func toggled(_ widget: Annot) -> [Bool] {
        guard widget.isOn else {
            let unison = kind == .checkbox || flags.contains(.radiosInUnison)
            return widgets.map { $0 == widget || unison && $0.onState == widget.onState }
        }
        return kind == .checkbox || !flags.contains(.noToggleToOff) ? widgets.map { _ in false } : states
    }

    func set(states new: [Bool]) {
        var chosen = Self.off
        for (widget, on) in zip(widgets, new) {
            let state = on ? widget.onState ?? Self.off : Self.off
            if widget.state != state { widget.state = state }
            if chosen == Self.off { chosen = state }
        }
        if value?.name != chosen { value = .name(chosen) }
    }

    var selection: [Int] {
        let options = options
        let values = _strings(value)
        let indices = selected.filter(options.indices.contains)
        if !indices.isEmpty, Set(indices.map { options[$0].export }) == Set(values) { return indices }
        return values.compactMap(_index).sorted()
    }

    var defaultSelection: [Int] {
        _strings(defaultValue).compactMap(_index).sorted()
    }

    func select(_ indices: [Int]) {
        let options = options
        let picked = _picked(indices, among: options)
        let new = _choice(picked, among: options)
        if value != new { value = new }
        let ambiguous = Dictionary(grouping: options) { $0.export }.values.contains { Set($0.map(\.display)).count > 1 }
        let marked = isMultiSelect || ambiguous ? picked : []
        if selected != marked { selected = marked }
    }

    func selectDefault(_ indices: [Int]) {
        let options = options
        let new = _choice(_picked(indices, among: options), among: options)
        if defaultValue != new { defaultValue = new }
    }

    func reset() {
        switch kind {
        case .checkbox, .radio:
            set(states: states(for: defaultString))
            if defaultValue == nil { value = nil }
        case .list:
            select(defaultSelection)
        case .text, .combo:
            let new = defaultValue.map { value -> PDFValue in if case .stream = value { .text(_string(value)) } else { value } }
            if value != new { value = new }
            _enrich(_string(new))
        case .push, .signature, nil:
            break
        }
    }

    var lock: [String: PDFValue] {
        store.dict(dict["Lock"])
    }

    var locked: [Field] {
        let lock = lock
        guard !lock.isEmpty else { return [] }
        let names = store.array(lock["Fields"]).compactMap { store.resolve($0).text }
        let action = store.resolve(lock["Action"]).name
        return doc.fields.filter { field in
            guard field != self, field.kind != nil else { return false }
            let listed = names.contains { field.name == $0 || field.name.hasPrefix($0 + ".") }
            return switch action {
            case "Include": listed
            case "Exclude": !listed
            default: true
            }
        }
    }

    private func _enrich(_ text: String) {
        guard kind == .text, flags.contains(.richText) else { return }
        let attrs = DefaultAppearance(defaultAppearance).attributes(alignment: quadding, resources: inherited("DR"), in: store)
        let rich: PDFValue? = isSecret || text.isEmpty ? nil : .text(RichText.xhtml(NSAttributedString(string: text, attributes: attrs)))
        if store.dict(named.ref)["RV"] != rich { named.set("RV", rich) }
    }

    private func _picked(_ indices: [Int], among options: [(export: String, display: String)]) -> [Int] {
        let sorted = Set(indices).filter(options.indices.contains).sorted()
        return isMultiSelect ? sorted : Array(sorted.prefix(1))
    }

    private func _choice(_ indices: [Int], among options: [(export: String, display: String)]) -> PDFValue? {
        // v holds export value instead of display text
        let values = indices.map { PDFValue.text(options[$0].export) }
        return values.count > 1 ? .array(values) : values.first
    }

    private func _index(of text: String) -> Int? {
        let options = options
        return options.firstIndex { $0.export == text } ?? options.firstIndex { $0.display == text }
    }

    private func _strings(_ value: PDFValue?) -> [String] {
        guard let value else { return [] }
        if let items = value.array { return items.map { _string(store.resolve($0)) } }
        let text = _string(value)
        return text.isEmpty && value.name == nil && value.data == nil ? [] : [text]
    }

    private func _string(_ value: PDFValue?) -> String {
        switch value {
        case .stream?: (try? store.decoded(value)).flatMap { PDFValue.string($0).text } ?? ""
        case let .array(items)?: items.first.map { _string(store.resolve($0)) } ?? ""
        default: value?.text ?? value?.name ?? ""
        }
    }
}

extension Annot {
    var isWidget: Bool {
        subtype == "Widget"
    }

    var field: Field {
        doc.field(of: self)
    }

    var kidIndex: Int? {
        let field = field
        guard field.num != num else { return nil }
        return store.array(field.dict["Kids"]).firstIndex { $0.ref == num }
    }

    var onState: String? {
        guard case let .dict(normal) = store.resolve(store.dict(dict["AP"])["N"]) else { return nil }
        return normal.keys.sorted().first { $0 != Field.off }
    }

    var isOn: Bool {
        state.map { $0 != Field.off } ?? false
    }

    var isActive: Bool {
        isWidget && isVisible && field.kind != nil && !field.isReadOnly
    }

    var isFillable: Bool {
        isActive && field.kind != .push
    }

    var isFrozen: Bool {
        isWidget && (flags.contains(.locked) || field.kind == .signature && field.value?.dict != nil)
    }

    var slot: CGRect {
        rect.insetBy(dx: 2, dy: 2)
    }

    var look: DefaultAppearance {
        DefaultAppearance(defaultAppearance ?? field.defaultAppearance)
    }

    func restyle(_ change: (inout DefaultAppearance) -> Void) {
        var look = look
        change(&look)
        defaultAppearance = look.string
        doc.addFont(look.font)
    }

    func edit(_ key: String, _ change: (inout [String: PDFValue]) -> Void) {
        var entries = store.dict(dict[key])
        change(&entries)
        self[key] = .dict(entries)
    }

    func border(_ change: (inout [String: PDFValue]) -> Void) {
        edit("BS") { entries in
            entries["Type"] = .name("Border")
            change(&entries)
        }
    }
}

enum TabOrder {
    private static let slack: CGFloat = 3

    static func ordered(_ widgets: [Annot], on page: Page) -> [Annot] {
        let transform = page.transform
        let rects = Dictionary(widgets.map { ($0, $0.rect.applying(transform)) }) { first, _ in first }
        func rect(_ widget: Annot) -> CGRect {
            rects[widget] ?? widget.rect
        }
        switch page.store.resolve(page.dict["Tabs"]).name {
        case "R", "S":
            return widgets.sorted { before(rect($0), rect($1), byRow: true) }
        case "C":
            return widgets.sorted { before(rect($0), rect($1), byRow: false) }
        default:
            return widgets
        }
    }

    static func before(_ a: CGRect, _ b: CGRect, byRow: Bool) -> Bool {
        if byRow {
            if abs(a.minY - b.minY) > slack, abs(a.maxY - b.maxY) > slack { return a.maxY > b.maxY }
            return a.minX < b.minX
        }
        if abs(a.minX - b.minX) > slack { return a.minX < b.minX }
        return a.maxY > b.maxY
    }
}
