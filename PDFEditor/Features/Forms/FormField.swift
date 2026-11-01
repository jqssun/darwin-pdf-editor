import PDFKit

enum FieldKind {
    case text, checkbox, radio, push, combo, list, signature
}

extension PDFAnnotationKey {
    static let selectedIndices = PDFAnnotationKey(rawValue: "/I")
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
        ((value(forAnnotationKey: .widgetFieldFlags) as? NSNumber)?.intValue ?? 0) & (1 << 18) != 0
    }

    /// size 0 means auto size
    var daFontSize: CGFloat? {
        guard let da = value(forAnnotationKey: .defaultAppearance) as? String else { return nil }
        let parts = da.split(separator: " ")
        guard let tf = parts.firstIndex(of: "Tf"), tf > 0, let size = Double(parts[tf - 1]) else { return nil }
        return CGFloat(size)
    }
}

@MainActor
struct FormField {
    static let off = "Off"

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

    /// by widget
    func toggled(_ widget: PDFAnnotation) -> [Bool] {
        guard widget.buttonWidgetState != .onState else {
            return kind == .checkbox || widget.allowsToggleToOff ? widgets.map { _ in false } : states
        }
        let peers = kind == .checkbox || widget.radiosInUnison
        return widgets.map { $0 === widget || (peers && $0.buttonWidgetStateString == widget.buttonWidgetStateString) }
    }

    func restore(_ states: [Bool]) {
        // offs first so pdfkit's shared field value ends on the selected state
        for (widget, on) in zip(widgets, states).sorted(by: { !$0.1 && $1.1 }) {
            widget.buttonWidgetState = on ? .onState : .offState
            widget.setValue("/" + (on ? widget.buttonWidgetStateString : Self.off), forAnnotationKey: .appearanceState)
        }
    }

    func apply(_ value: String) {
        switch kind {
        case .checkbox, .radio:
            restore(states(for: value))
        case .list:
            let index = widgets.first?.choices?.firstIndex(of: value)
            for widget in widgets {
                widget.widgetStringValue = value
                widget.setValue(index.map { [NSNumber(value: $0)] } ?? [], forAnnotationKey: .selectedIndices)
            }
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
        var defaultValue: String?
        var lock: Lock?
        var hasFormat = false
    }

    private(set) var nodes: [String: Node] = [:]

    init(document: PDFDocument) {
        guard let catalog = document.documentRef?.catalog,
              let form = Self._dictionary(catalog, "AcroForm"),
              let fields = Self._array(form, "Fields") else { return }
        _walk(fields, prefix: "", inherited: Node())
    }

    func defaultValue(for field: FormField) -> String {
        if let value = nodes[field.name]?.defaultValue { return value }
        switch field.kind {
        case .checkbox, .radio: return FormField.off
        default: return field.widgets.first?.widgetDefaultStringValue ?? ""
        }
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
            let partial = Self._text(dict, "T")
            let name = partial.map { prefix.isEmpty ? $0 : prefix + "." + $0 } ?? prefix
            var node = inherited
            node.defaultValue = Self._value(dict, "DV") ?? inherited.defaultValue
            if let lock = Self._dictionary(dict, "Lock") {
                node.lock = Lock(action: Self._name(lock, "Action") ?? "All", fields: Self._strings(lock, "Fields"))
            }
            if let actions = Self._dictionary(dict, "AA"), Self._dictionary(actions, "F") != nil {
                node.hasFormat = true
            }
            if partial != nil {
                nodes[name] = node
            }
            if let children = Self._array(dict, "Kids") {
                _walk(children, prefix: name, inherited: node)
            }
        }
    }

    private static func _dictionary(_ dict: CGPDFDictionaryRef, _ key: String) -> CGPDFDictionaryRef? {
        var out: CGPDFDictionaryRef?
        return CGPDFDictionaryGetDictionary(dict, key, &out) ? out : nil
    }

    private static func _array(_ dict: CGPDFDictionaryRef, _ key: String) -> CGPDFArrayRef? {
        var out: CGPDFArrayRef?
        return CGPDFDictionaryGetArray(dict, key, &out) ? out : nil
    }

    private static func _name(_ dict: CGPDFDictionaryRef, _ key: String) -> String? {
        var out: UnsafePointer<CChar>?
        return CGPDFDictionaryGetName(dict, key, &out) ? out.map { String(cString: $0) } : nil
    }

    private static func _text(_ dict: CGPDFDictionaryRef, _ key: String) -> String? {
        var out: CGPDFStringRef?
        guard CGPDFDictionaryGetString(dict, key, &out), let out else { return nil }
        return CGPDFStringCopyTextString(out) as String?
    }

    private static func _value(_ dict: CGPDFDictionaryRef, _ key: String) -> String? {
        if let name = _name(dict, key) { return name }
        if let text = _text(dict, key) { return text }
        var array: CGPDFArrayRef?
        guard CGPDFDictionaryGetArray(dict, key, &array), let array, CGPDFArrayGetCount(array) > 0 else { return nil }
        var first: CGPDFStringRef?
        guard CGPDFArrayGetString(array, 0, &first), let first else { return nil }
        return CGPDFStringCopyTextString(first) as String?
    }

    private static func _strings(_ dict: CGPDFDictionaryRef, _ key: String) -> [String] {
        guard let array = _array(dict, key) else { return [] }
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
