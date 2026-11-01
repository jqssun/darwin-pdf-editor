import PDFKit

struct FormActions {
    struct Widget {
        let name: String
        let rect: CGRect
        var actions: [String: String]
    }

    static let fieldTriggers: Set = ["K", "F", "V", "C"]
    private static let triggers = ["K", "F", "V", "C", "Fo", "Bl", "D", "U", "E", "X"]

    private(set) var document: [String] = []
    private(set) var fields: [String: [String: String]] = [:]
    private(set) var widgets: [Widget] = []
    private(set) var order: [String] = []

    var isEmpty: Bool {
        document.isEmpty && fields.isEmpty && widgets.isEmpty
    }

    init(document pdf: PDFDocument) {
        guard let catalog = pdf.documentRef?.catalog else { return }
        if let names = PDFLookup.dict(catalog, "Names"), let tree = PDFLookup.dict(names, "JavaScript") {
            _names(tree, depth: 0)
        }
        if let open = PDFLookup.dict(catalog, "OpenAction"), let script = Self._script(open) {
            document.append(script)
        }
        if let page = pdf.page(at: 0)?.pageRef?.dictionary, let aa = PDFLookup.dict(page, "AA"), let open = PDFLookup.dict(aa, "O"),
           let script = Self._script(open)
        {
            document.append(script)
        }
        guard let form = PDFLookup.dict(catalog, "AcroForm"), let roots = PDFLookup.array(form, "Fields") else { return }
        var names: [CGPDFDictionaryRef: String] = [:]
        _walk(roots, prefix: "", names: &names, depth: 0)
        if let co = PDFLookup.array(form, "CO") {
            order = (0 ..< CGPDFArrayGetCount(co)).compactMap { PDFLookup.dict(co, $0).flatMap { names[$0] } }
        }
    }

    func script(_ trigger: String, field: String) -> String? {
        fields[field]?[trigger]
    }

    func script(_ trigger: String, widget: PDFAnnotation) -> String? {
        let name = widget.fieldName ?? ""
        return widgets.first { $0.name == name && Self._same($0.rect, widget.bounds) }?.actions[trigger]
    }

    @MainActor
    mutating func set(_ trigger: String, script: String, field: FormField) {
        guard !Self.fieldTriggers.contains(trigger) else {
            fields[field.name, default: [:]][trigger] = script
            return
        }
        for widget in field.widgets {
            if let index = widgets.firstIndex(where: { $0.name == field.name && Self._same($0.rect, widget.bounds) }) {
                widgets[index].actions[trigger] = script
            } else {
                widgets.append(Widget(name: field.name, rect: widget.bounds, actions: [trigger: script]))
            }
        }
    }

    private mutating func _names(_ node: CGPDFDictionaryRef, depth: Int) {
        if depth < 32, let kids = PDFLookup.array(node, "Kids") {
            for index in 0 ..< CGPDFArrayGetCount(kids) {
                if let kid = PDFLookup.dict(kids, index) { _names(kid, depth: depth + 1) }
            }
        }
        guard let pairs = PDFLookup.array(node, "Names") else { return }
        for index in stride(from: 1, to: CGPDFArrayGetCount(pairs), by: 2) {
            if let action = PDFLookup.dict(pairs, index), let script = Self._script(action) { document.append(script) }
        }
    }

    private mutating func _walk(_ kids: CGPDFArrayRef, prefix: String, names: inout [CGPDFDictionaryRef: String], depth: Int) {
        for index in 0 ..< CGPDFArrayGetCount(kids) {
            guard let dict = PDFLookup.dict(kids, index), names[dict] == nil else { continue }
            let partial = PDFLookup.text(dict, "T")
            let name = partial.map { prefix.isEmpty ? $0 : prefix + "." + $0 } ?? prefix
            names[dict] = name
            var actions: [String: String] = [:]
            if let aa = PDFLookup.dict(dict, "AA") {
                for trigger in Self.triggers {
                    if let action = PDFLookup.dict(aa, trigger), let script = Self._script(action) { actions[trigger] = script }
                }
            }
            if let action = PDFLookup.dict(dict, "A"), let script = Self._script(action) {
                actions["A"] = script
            }
            let field = actions.filter { Self.fieldTriggers.contains($0.key) }
            if !field.isEmpty {
                fields[name, default: [:]].merge(field) { $1 }
            }
            let widget = actions.filter { !Self.fieldTriggers.contains($0.key) }
            if !widget.isEmpty, let rect = Self._rect(dict) {
                widgets.append(Widget(name: name, rect: rect, actions: widget))
            }
            if depth < 32, let children = PDFLookup.array(dict, "Kids") {
                _walk(children, prefix: name, names: &names, depth: depth + 1)
            }
        }
    }

    private static func _script(_ action: CGPDFDictionaryRef, depth: Int = 0) -> String? {
        var parts: [String] = []
        if PDFLookup.name(action, "S") == "JavaScript", let script = _javaScript(action) {
            parts.append(script)
        }
        if depth < 8 {
            if let next = PDFLookup.dict(action, "Next") {
                parts += _script(next, depth: depth + 1).map { [$0] } ?? []
            } else if let next = PDFLookup.array(action, "Next") {
                parts += (0 ..< CGPDFArrayGetCount(next)).compactMap { PDFLookup.dict(next, $0).flatMap { _script($0, depth: depth + 1) } }
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: "\n")
    }

    private static func _javaScript(_ action: CGPDFDictionaryRef) -> String? {
        if let text = PDFLookup.text(action, "JS") { return text }
        var stream: CGPDFStreamRef?
        var format = CGPDFDataFormat.raw
        guard CGPDFDictionaryGetStream(action, "JS", &stream), let stream,
              let data = CGPDFStreamCopyData(stream, &format) as Data? else { return nil }
        if data.starts(with: [0xFE, 0xFF]) { return String(data: data.dropFirst(2), encoding: .utf16BigEndian) }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
    }

    private static func _same(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 0.5 && abs(a.minY - b.minY) < 0.5 && abs(a.maxX - b.maxX) < 0.5 && abs(a.maxY - b.maxY) < 0.5
    }

    private static func _rect(_ dict: CGPDFDictionaryRef) -> CGRect? {
        guard let array = PDFLookup.array(dict, "Rect"), CGPDFArrayGetCount(array) == 4 else { return nil }
        var values = [CGPDFReal](repeating: 0, count: 4)
        for index in 0 ..< 4 where !CGPDFArrayGetNumber(array, index, &values[index]) {
            return nil
        }
        return CGRect(corners: CGPoint(x: values[0], y: values[1]), CGPoint(x: values[2], y: values[3]))
    }
}
