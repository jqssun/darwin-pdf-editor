import PDFKit

enum FieldKind {
    case text, checkbox, radio, push, combo, list, signature
}

extension PDFAnnotationKey {
    static let selectedIndices = PDFAnnotationKey(rawValue: "/I")
    static let topIndex = PDFAnnotationKey(rawValue: "/TI")
}

extension PDFAnnotation {
    var fieldKind: FieldKind? {
        guard type == "Widget" else { return nil }
        switch widgetFieldType {
        case .text: return .text
        case .choice: return isListChoice ? .list : .combo
        case .signature: return .signature
        case .button:
            switch widgetControlType {
            case .checkBoxControl: return .checkbox
            case .radioButtonControl: return .radio
            default: return .push
            }
        default: return nil
        }
    }

    var isHiddenWidget: Bool {
        let flags = (value(forAnnotationKey: .flags) as? NSNumber)?.intValue ?? 0
        return flags & 0b100010 != 0
    }

    var isFillable: Bool {
        fieldKind != nil && fieldKind != .push && !isReadOnly && !isHiddenWidget
    }

    var isEditableCombo: Bool {
        _fieldFlags & (1 << 18) != 0
    }

    var isMultiSelect: Bool {
        _fieldFlags & (1 << 21) != 0
    }

    private var _fieldFlags: Int {
        (value(forAnnotationKey: .widgetFieldFlags) as? NSNumber)?.intValue ?? 0
    }

    var selectedIndices: [Int]? {
        if let indices = value(forAnnotationKey: .selectedIndices) as? [NSNumber] { return indices.map(\.intValue) }
        guard value(forAnnotationKey: .widgetValue) != nil else { return nil }
        return widgetStringValue.flatMap(optionIndex).map { [$0] } ?? []
    }

    func optionIndex(of value: String) -> Int? {
        values?.firstIndex(of: value) ?? choices?.firstIndex(of: value)
    }

    /// size 0 means auto size
    var daFontSize: CGFloat? {
        guard let da = value(forAnnotationKey: .defaultAppearance) as? String else { return nil }
        let parts = da.split(separator: " ")
        guard let tf = parts.firstIndex(of: "Tf"), tf > 0, let size = Double(parts[tf - 1]) else { return nil }
        return CGFloat(size)
    }

    var fieldFont: NSFont {
        let font = font ?? .systemFont(ofSize: 12)
        guard daFontSize == 0 else { return font }
        let size = isMultiline || fieldKind == .list ? 12 : max(4, min(12, bounds.height - 4))
        return NSFont(descriptor: font.fontDescriptor, size: size) ?? font
    }
}

@MainActor
struct FormField {
    nonisolated static let off = "Off"

    let name: String
    let kind: FieldKind
    let widgets: [PDFAnnotation]

    init?(_ widget: PDFAnnotation, in document: PDFDocument) {
        guard let kind = widget.fieldKind else { return nil }
        self.kind = kind
        let name = widget.fieldName ?? ""
        self.name = name
        widgets = name.isEmpty ? [widget] : Self.widgets(in: document).filter { $0.fieldName == name }
    }

    static func widgets(in document: PDFDocument) -> [PDFAnnotation] {
        (0 ..< document.pageCount).flatMap { document.page(at: $0)?.annotations ?? [] }.filter { $0.fieldKind != nil }
    }

    static func all(in document: PDFDocument) -> [FormField] {
        var seen = Set<String>()
        return widgets(in: document).compactMap { widget in
            if let name = widget.fieldName, !name.isEmpty {
                guard seen.insert(name).inserted else { return nil }
            }
            return FormField(widget, in: document)
        }
    }

    var value: String {
        switch kind {
        case .checkbox, .radio: widgets.first { $0.buttonWidgetState == .onState }?.buttonWidgetStateString ?? Self.off
        default: widgets.first?.widgetStringValue ?? ""
        }
    }

    var pages: [Int] {
        Array(Set(widgets.compactMap { widget in widget.page.flatMap { $0.document?.index(for: $0) } }))
    }

    func normalized(_ value: String) -> String {
        guard kind == .text, let widget = widgets.first else { return value }
        var text = widget.isMultiline ? value : value.replacingOccurrences(of: "\r\n|\r|\n", with: " ", options: .regularExpression)
        if widget.maximumLength > 0 {
            text = String(text.prefix(widget.maximumLength))
        }
        return text
    }

    var isButton: Bool {
        kind == .checkbox || kind == .radio
    }

    var states: [Bool] {
        widgets.map { $0.buttonWidgetState == .onState }
    }

    func states(for value: String) -> [Bool] {
        widgets.map { $0.buttonWidgetStateString == value }
    }

    func toggled(_ widget: PDFAnnotation) -> [Bool] {
        guard widget.buttonWidgetState != .onState else {
            return kind == .checkbox || widget.allowsToggleToOff ? widgets.map { _ in false } : states
        }
        let peers = kind == .checkbox || widget.radiosInUnison
        return widgets.map { $0 === widget || (peers && $0.buttonWidgetStateString == widget.buttonWidgetStateString) }
    }

    func restore(_ states: [Bool]) {
        // offs first so pdfkit's shared field value ends on selected state
        for (widget, on) in zip(widgets, states).sorted(by: { !$0.1 && $1.1 }) {
            widget.buttonWidgetState = on ? .onState : .offState
            widget.setValue("/" + (on ? widget.buttonWidgetStateString : Self.off), forAnnotationKey: .appearanceState)
        }
    }

    var isMultiSelect: Bool {
        widgets.first?.isMultiSelect == true
    }

    var selection: [Int] {
        guard let widget = widgets.first else { return [] }
        if let indices = widget.selectedIndices { return indices }
        return widget.page?.document.map { FormTree(document: $0).selection(for: self) } ?? []
    }

    func select(_ indices: [Int]) {
        let sorted = indices.sorted()
        for widget in widgets {
            let choices = widget.choices ?? []
            widget.widgetStringValue = sorted.first.flatMap { choices.indices.contains($0) ? choices[$0] : nil } ?? ""
            if sorted.isEmpty {
                widget.removeValue(forAnnotationKey: .selectedIndices)
            } else {
                widget.setValue(sorted.map { NSNumber(value: $0) }, forAnnotationKey: .selectedIndices)
            }
        }
    }

    func apply(_ value: String) {
        switch kind {
        case .checkbox, .radio:
            restore(states(for: value))
        case .list:
            select(widgets.first?.optionIndex(of: value).map { [$0] } ?? [])
        case .text, .combo:
            let text = normalized(value)
            for widget in widgets {
                widget.widgetStringValue = text
            }
        case .push, .signature:
            break
        }
    }
}

@MainActor
struct FormTree {
    struct Lock: Equatable {
        let action: String
        let fields: [String]
    }

    struct Node {
        var defaults: [String] = []
        var values: [String] = []
        var indices: [Int] = []
        var lock: Lock?
        var hasFormat = false
    }

    private(set) var nodes: [String: Node] = [:]

    init(document: PDFDocument) {
        guard let catalog = document.documentRef?.catalog,
              let form = PDFLookup.dict(catalog, "AcroForm"),
              let fields = PDFLookup.array(form, "Fields") else { return }
        _walk(fields, prefix: "", inherited: Node())
    }

    func defaultValue(for field: FormField) -> String {
        if let value = nodes[field.name]?.defaults.first { return value }
        switch field.kind {
        case .checkbox, .radio: return FormField.off
        default: return field.widgets.first?.widgetDefaultStringValue ?? ""
        }
    }

    func defaultSelection(for field: FormField) -> [Int] {
        _indices(of: nodes[field.name]?.defaults ?? [], in: field)
    }

    func selection(for field: FormField) -> [Int] {
        guard let node = nodes[field.name] else { return [] }
        return node.indices.isEmpty ? _indices(of: node.values, in: field) : node.indices
    }

    private func _indices(of values: [String], in field: FormField) -> [Int] {
        guard let widget = field.widgets.first else { return [] }
        return values.compactMap(widget.optionIndex).sorted()
    }

    func locked(by field: FormField, among names: [String]) -> [String] {
        guard let node = nodes[field.name], !node.hasFormat, let lock = node.lock else { return [] }
        let others = names.filter { $0 != field.name }
        switch lock.action {
        case "Include": return others.filter(lock.fields.contains)
        case "Exclude": return others.filter { !lock.fields.contains($0) }
        default: return others
        }
    }

    private mutating func _walk(_ kids: CGPDFArrayRef, prefix: String, inherited: Node) {
        for index in 0 ..< CGPDFArrayGetCount(kids) {
            var dict: CGPDFDictionaryRef?
            guard CGPDFArrayGetDictionary(kids, index, &dict), let dict else { continue }
            let partial = PDFLookup.text(dict, "T")
            let name = partial.map { prefix.isEmpty ? $0 : prefix + "." + $0 } ?? prefix
            var node = inherited
            let defaults = Self._values(dict, "DV")
            node.defaults = defaults.isEmpty ? inherited.defaults : defaults
            node.values = Self._values(dict, "V")
            node.indices = Self._integers(dict, "I")
            if let lock = PDFLookup.dict(dict, "Lock") {
                node.lock = Lock(action: PDFLookup.name(lock, "Action") ?? "All", fields: Self._strings(lock, "Fields"))
            }
            if let actions = PDFLookup.dict(dict, "AA"), PDFLookup.dict(actions, "F") != nil {
                node.hasFormat = true
            }
            if partial != nil {
                nodes[name] = node
            }
            if let children = PDFLookup.array(dict, "Kids") {
                _walk(children, prefix: name, inherited: node)
            }
        }
    }

    private static func _values(_ dict: CGPDFDictionaryRef, _ key: String) -> [String] {
        if let name = PDFLookup.name(dict, key) { return [name] }
        if let text = PDFLookup.text(dict, key) { return [text] }
        return _strings(dict, key)
    }

    private static func _integers(_ dict: CGPDFDictionaryRef, _ key: String) -> [Int] {
        guard let array = PDFLookup.array(dict, key) else { return [] }
        return (0 ..< CGPDFArrayGetCount(array)).compactMap { index in
            var out: CGPDFInteger = 0
            return CGPDFArrayGetInteger(array, index, &out) ? out : nil
        }
    }

    private static func _strings(_ dict: CGPDFDictionaryRef, _ key: String) -> [String] {
        guard let array = PDFLookup.array(dict, key) else { return [] }
        return (0 ..< CGPDFArrayGetCount(array)).compactMap { index in
            var out: CGPDFStringRef?
            guard CGPDFArrayGetString(array, index, &out), let out else { return nil }
            return CGPDFStringCopyTextString(out) as String?
        }
    }
}

enum TabOrder {
    private static let slack: CGFloat = 3

    static func ordered(_ widgets: [PDFAnnotation], on page: PDFPage) -> [PDFAnnotation] {
        let transform = page.transform(for: .cropBox)
        let rects = Dictionary(uniqueKeysWithValues: widgets.map { (ObjectIdentifier($0), $0.bounds.applying(transform)) })
        func rect(_ widget: PDFAnnotation) -> CGRect {
            rects[ObjectIdentifier(widget)] ?? widget.bounds
        }
        switch tabs(of: page) {
        case "R", "S":
            return widgets.sorted { before(rect($0), rect($1), byRow: true) }
        case "C":
            return widgets.sorted { before(rect($0), rect($1), byRow: false) }
        default:
            return widgets
        }
    }

    static func tabs(of page: PDFPage) -> String? {
        guard let dict = page.pageRef?.dictionary else { return nil }
        var out: UnsafePointer<CChar>?
        return CGPDFDictionaryGetName(dict, "Tabs", &out) ? out.map { String(cString: $0) } : nil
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
