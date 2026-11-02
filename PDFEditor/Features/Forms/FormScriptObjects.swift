import AppKit
@preconcurrency import JavaScriptCore
import PDFKit

extension FormScripts {
    private typealias Getter = @MainActor (FormScripts, FormField) -> Any?
    private typealias Setter = @MainActor (FormScripts, FormField, JSValue) -> Void
    private typealias Method = @MainActor (FormScripts, FormField, [Any]) -> Any?

    private static let tooltip = PDFAnnotationKey(rawValue: "/TU")
    private static let styles: [PDFBorderStyle: String] = [
        .solid: "solid", .dashed: "dashed", .beveled: "beveled", .inset: "inset", .underline: "underline"
    ]
    private static let triggers = [
        "MouseUp": "U", "MouseDown": "D", "MouseEnter": "E", "MouseExit": "X", "OnFocus": "Fo", "OnBlur": "Bl", "Keystroke": "K",
        "Validate": "V", "Calculate": "C", "Format": "F"
    ]
    private static let aliases = ["borderColor": "strokeColor", "borderWidth": "lineWidth", "fgColor": "textColor"]
    private static let kinds: [FieldKind: String] = [
        .text: "text", .checkbox: "checkbox", .radio: "radiobutton", .push: "button", .combo: "combobox", .list: "listbox",
        .signature: "signature"
    ]

    private static let getters: [String: Getter] = [
        "type": { _, field in kinds[field.kind] },
        "value": { _, field in
            guard !field.isButton, let number = number(field.value) else { return field.value }
            return number
        },
        "valueAsString": { _, field in field.value },
        "defaultValue": { scripts, field in FormTree(document: scripts.document).defaultValue(for: field) },
        "charLimit": { _, field in field.widgets[0].maximumLength },
        "readonly": { _, field in field.widgets[0].isReadOnly },
        "required": { _, field in _flags(field.widgets[0], .widgetFieldFlags) & 2 != 0 },
        "userName": { _, field in field.widgets[0].value(forAnnotationKey: tooltip) as? String ?? "" },
        "hidden": { _, field in _flags(field.widgets[0], .flags) & 2 != 0 },
        "print": { _, field in _flags(field.widgets[0], .flags) & 4 != 0 },
        "display": { _, field in _display(_flags(field.widgets[0], .flags)) },
        "numItems": { _, field in field.widgets[0].choices?.count ?? 0 },
        "page": { _, field in
            let pages = field.widgets.compactMap { widget in widget.page.flatMap { $0.document?.index(for: $0) } }
            return pages.count == 1 ? pages[0] as Any : pages
        },
        "fillColor": { _, field in _color(_characteristics(field.widgets[0])?.backgroundColor) },
        "strokeColor": { _, field in _color(_characteristics(field.widgets[0])?.borderColor) },
        "lineWidth": { _, field in Double(field.widgets[0].border?.lineWidth ?? 1) },
        "textColor": { _, field in _color(field.widgets[0].fontColor) },
        "textFont": { _, field in field.widgets[0].font?.fontName ?? "" },
        "textSize": { _, field in Double(field.widgets[0].daFontSize ?? field.widgets[0].font?.pointSize ?? 0) },
        "rect": { _, field in
            let rect = field.widgets[0].bounds
            return [rect.minX, rect.maxY, rect.maxX, rect.minY].map(Double.init)
        },
        "currentValueIndices": { _, field in field.widgets[0].choices?.firstIndex(of: field.value) ?? -1 },
        "borderStyle": { _, field in styles[field.widgets[0].border?.style ?? .solid] }
    ]

    private static let setters: [String: Setter] = [
        "value": { scripts, field, value in scripts.assign(field, text(value)) },
        "charLimit": { scripts, field, value in scripts._change(field, \.maximumLength, Int(value.toInt32())) },
        "readonly": { scripts, field, value in scripts._change(field, \.isReadOnly, value.toBool()) },
        "required": { scripts, field, value in scripts._flag(field, .widgetFieldFlags, 2, value.toBool()) },
        "userName": { scripts, field, value in scripts._change(field, tooltip) { _ in text(value) } },
        "hidden": { scripts, field, value in scripts._flag(field, .flags, 2, value.toBool()) },
        "print": { scripts, field, value in scripts._flag(field, .flags, 4, value.toBool()) },
        "display": { scripts, field, value in
            let bits = [4, 2, 0, 36][min(max(Int(value.toInt32()), 0), 3)]
            scripts._change(field, .flags) { widget in
                let flags = _flags(widget, .flags), next = flags & ~38 | bits
                return next == flags ? nil : NSNumber(value: next)
            }
        },
        "fillColor": { scripts, field, value in scripts._characteristics(field, value, \.backgroundColor) },
        "strokeColor": { scripts, field, value in scripts._characteristics(field, value, \.borderColor) },
        "lineWidth": { scripts, field, value in scripts._border(field) { $0.lineWidth = value.toDouble() } },
        "textColor": { scripts, field, value in scripts._fontColor(field, value) },
        "textFont": { scripts, field, value in scripts._font(field) { NSFont(name: text(value), size: $0.pointSize) } },
        "textSize": { scripts, field, value in
            guard value.toDouble() > 0 else { return }
            scripts._font(field) { NSFont(descriptor: $0.fontDescriptor, size: value.toDouble()) }
        },
        "rect": { scripts, field, value in
            let numbers = value.toArray()?.compactMap { ($0 as? NSNumber)?.doubleValue } ?? []
            guard numbers.count == 4 else { return }
            scripts._change(field, \.bounds, CGRect(corners: CGPoint(x: numbers[0], y: numbers[1]), CGPoint(x: numbers[2], y: numbers[3])))
        },
        "currentValueIndices": { scripts, field, value in
            let index = (value.toArray()?.first as? NSNumber)?.intValue ?? Int(value.toInt32())
            guard let choices = field.widgets[0].choices, choices.indices.contains(index) else { return }
            scripts.assign(field, choices[index])
        },
        "borderStyle": { scripts, field, value in
            guard let style = styles.first(where: { $0.value == text(value) })?.key else { return }
            scripts._border(field) { $0.style = style }
        }
    ]

    private static let methods: [String: Method] = [
        "getItemAt": { _, field, args in
            let choices = field.widgets[0].choices ?? []
            let index = (args.first as? NSNumber)?.intValue ?? 0
            return choices.indices.contains(index) ? choices[index] : choices.last.flatMap { index < 0 ? $0 : nil }
        },
        "insertItemAt": { scripts, field, args in
            guard let name = args.first.map({ "\($0)" }) else { return nil }
            let index = (args.count > 2 ? args[2] as? NSNumber : nil)?.intValue ?? 0
            scripts._choices(field) { choices in
                var items = choices
                items.insert(name, at: min(max(index, 0), items.count))
                return items
            }
            return nil
        },
        "deleteItemAt": { scripts, field, args in
            let index = (args.first as? NSNumber)?.intValue ?? field.widgets[0].choices?.firstIndex(of: field.value) ?? -1
            scripts._choices(field) { choices in choices.enumerated().filter { $0.offset != index }.map(\.element) }
            return nil
        },
        "clearItems": { scripts, field, _ in
            scripts._choices(field) { _ in [] }
            return nil
        },
        "setItems": { scripts, field, args in
            let items = (args.first as? [Any] ?? []).map { (($0 as? [Any])?.first).map { "\($0)" } ?? "\($0)" }
            scripts._choices(field) { _ in items }
            return nil
        },
        "checkThisBox": { scripts, field, args in
            let index = (args.first as? NSNumber)?.intValue ?? 0
            guard field.isButton, field.states.indices.contains(index) else { return nil }
            let on = args.count > 1 ? (args[1] as? Bool ?? true) : true
            var states = field.kind == .radio && on ? field.states.map { _ in false } : field.states
            states[index] = on
            scripts.store(field, states: states)
            return nil
        },
        "isBoxChecked": { _, field, args in
            let index = (args.first as? NSNumber)?.intValue ?? 0
            return field.states.indices.contains(index) && field.states[index]
        },
        "defaultIsChecked": { _, _, _ in false },
        "buttonGetCaption": { _, field, _ in _characteristics(field.widgets[0])?.caption ?? "" },
        "buttonSetCaption": { scripts, field, args in
            let caption = args.first.map { "\($0)" }
            scripts._change(field, .widgetAppearanceDictionary) { widget in
                let next = _characteristics(widget)?.copy() as? PDFAppearanceCharacteristics ?? PDFAppearanceCharacteristics()
                next.caption = caption
                return next
            }
            return nil
        },
        "setAction": { scripts, field, args in
            guard args.count > 1, let trigger = triggers[args[0] as? String ?? ""] else { return nil }
            scripts.actions.set(trigger, script: "\(args[1])", field: field)
            return nil
        }
    ]

    func property(_ name: String, _ prop: String) -> JSValue {
        guard let field = group(name).first else { return jsValue(nil) }
        return jsValue(prop == "name" ? name : Self.getters[Self.aliases[prop] ?? prop]?(self, field))
    }

    func setProperty(_ name: String, _ prop: String, _ value: JSValue) {
        guard let setter = Self.setters[Self.aliases[prop] ?? prop] else { return }
        for field in group(name) {
            setter(self, field, value)
        }
    }

    func call(_ name: String, _ method: String, _ args: [Any]) -> JSValue {
        if method == "getArray" { return jsValue(group(name).map(\.name)) }
        guard let field = group(name).first, let run = Self.methods[method] else { return jsValue(nil) }
        return jsValue(run(self, field, args))
    }

    func docCall(_ method: String, _ args: [Any]) -> JSValue {
        switch method {
        case "getNthFieldName":
            let index = (args.first as? NSNumber)?.intValue ?? -1
            return jsValue(names.indices.contains(index) ? names[index] : nil)
        case "calculateNow":
            calculateNow()
        case "resetForm":
            let list = args.first as? [Any] ?? (args.first as? String).map { [$0] }
            let tree = FormTree(document: document)
            let fields = list.map { $0.flatMap { group("\($0)") } } ?? names.compactMap(field)
            for field in fields where field.kind != .push && field.kind != .signature {
                store(field, tree.defaultValue(for: field))
            }
        default:
            break
        }
        return jsValue(nil)
    }

    func docProperty(_ prop: String) -> JSValue {
        let values: [String: Any] = [
            "calculate": calculate, "documentFileName": document.documentURL?.lastPathComponent ?? "", "external": false,
            "numPages": document.pageCount, "pageNum": currentPage, "numFields": names.count,
            "URL": document.documentURL?.absoluteString ?? ""
        ]
        return jsValue(values[prop])
    }

    func setDocProperty(_ prop: String, _ value: JSValue) {
        switch prop {
        case "calculate": calculate = value.toBool()
        case "pageNum": navigate(to: Int(value.toInt32()))
        default: break
        }
    }

    static func number(_ text: String) -> Double? {
        let scanner = Scanner(string: text)
        scanner.charactersToBeSkipped = nil
        guard let value = scanner.scanDouble(), scanner.isAtEnd else { return nil }
        return value
    }

    private func _change<T: Equatable>(_ field: FormField, _ key: ReferenceWritableKeyPath<PDFAnnotation, T>, _ value: T) {
        for widget in field.widgets where widget[keyPath: key] != value {
            let old = widget[keyPath: key]
            record(field.pages, redo: { widget[keyPath: key] = value }, undo: { widget[keyPath: key] = old })
        }
    }

    private func _change(_ field: FormField, _ key: PDFAnnotationKey, _ make: (PDFAnnotation) -> Any?) {
        for widget in field.widgets {
            guard let next = make(widget) else { continue }
            let old = widget.value(forAnnotationKey: key)
            record(field.pages, redo: { widget.setValue(next, forAnnotationKey: key) }, undo: {
                if let old { widget.setValue(old, forAnnotationKey: key) } else { widget.removeValue(forAnnotationKey: key) }
            })
        }
    }

    private func _flag(_ field: FormField, _ key: PDFAnnotationKey, _ bits: Int, _ on: Bool) {
        _change(field, key) { widget in
            let flags = Self._flags(widget, key), next = on ? flags | bits : flags & ~bits
            return next == flags ? nil : NSNumber(value: next)
        }
    }

    private func _characteristics(
        _ field: FormField,
        _ value: JSValue,
        _ key: ReferenceWritableKeyPath<PDFAppearanceCharacteristics, NSColor?>
    ) {
        guard let color = Self._color(value) else { return }
        _change(field, .widgetAppearanceDictionary) { widget in
            let current = Self._characteristics(widget)
            guard !Self._same(current?[keyPath: key], color) else { return nil }
            let next = current?.copy() as? PDFAppearanceCharacteristics ?? PDFAppearanceCharacteristics()
            next[keyPath: key] = color
            return next
        }
    }

    private func _border(_ field: FormField, _ edit: (PDFBorder) -> Void) {
        for widget in field.widgets {
            let old = widget.border, next = old?.copy() as? PDFBorder ?? PDFBorder()
            edit(next)
            guard next.lineWidth != old?.lineWidth || next.style != old?.style else { continue }
            record(field.pages, redo: { widget.border = next }, undo: { widget.border = old })
        }
    }

    private func _fontColor(_ field: FormField, _ value: JSValue) {
        guard let color = Self._color(value) else { return }
        for widget in field.widgets where !Self._same(widget.fontColor, color) {
            let old = widget.fontColor
            record(field.pages, redo: { widget.fontColor = color }, undo: { widget.fontColor = old })
        }
    }

    private func _font(_ field: FormField, _ make: (NSFont) -> NSFont?) {
        for widget in field.widgets {
            let old = widget.font
            guard let base = old ?? NSFont(name: "Helvetica", size: 12), let next = make(base), next != old else { continue }
            record(field.pages, redo: { widget.font = next }, undo: { widget.font = old })
        }
    }

    private func _choices(_ field: FormField, _ edit: ([String]) -> [String]) {
        for widget in field.widgets {
            let old = widget.choices ?? [], next = edit(old)
            guard next != old else { continue }
            record(field.pages, redo: { widget.choices = next }, undo: { widget.choices = old })
        }
    }

    private static func _characteristics(_ widget: PDFAnnotation) -> PDFAppearanceCharacteristics? {
        widget.value(forAnnotationKey: .widgetAppearanceDictionary) as? PDFAppearanceCharacteristics
    }

    private static func _flags(_ widget: PDFAnnotation, _ key: PDFAnnotationKey) -> Int {
        (widget.value(forAnnotationKey: key) as? NSNumber)?.intValue ?? 0
    }

    private static func _display(_ flags: Int) -> Int {
        flags & 2 != 0 ? 1 : flags & 32 != 0 ? 3 : flags & 4 != 0 ? 0 : 2
    }

    private static func _color(_ color: NSColor?) -> [Any] {
        guard let color, color.alphaComponent > 0 else { return ["T"] }
        let model = color.type == .componentBased ? color.colorSpace.colorSpaceModel : .unknown
        if model == .gray, let gray = color.usingColorSpace(.deviceGray) {
            return ["G", Double(gray.whiteComponent)]
        }
        if model == .cmyk, let cmyk = color.usingColorSpace(.deviceCMYK) {
            return [
                "CMYK",
                Double(cmyk.cyanComponent),
                Double(cmyk.magentaComponent),
                Double(cmyk.yellowComponent),
                Double(cmyk.blackComponent)
            ]
        }
        guard let rgb = color.usingColorSpace(.deviceRGB) else { return ["T"] }
        return ["RGB", Double(rgb.redComponent), Double(rgb.greenComponent), Double(rgb.blueComponent)]
    }

    private static func _color(_ value: JSValue) -> NSColor?? {
        guard let array = value.toArray(), let space = array.first as? String else { return .none }
        let c = array.dropFirst().map { CGFloat(($0 as? NSNumber)?.doubleValue ?? 0) }
        switch space {
        case "T": return .some(nil)
        case "G" where c.count >= 1: return NSColor(deviceWhite: c[0], alpha: 1)
        case "RGB" where c.count >= 3: return NSColor(deviceRed: c[0], green: c[1], blue: c[2], alpha: 1)
        case "CMYK" where c.count >= 4: return NSColor(deviceCyan: c[0], magenta: c[1], yellow: c[2], black: c[3], alpha: 1)
        default: return .none
        }
    }

    private static func _same(_ a: NSColor?, _ b: NSColor?) -> Bool {
        guard let a, let b else { return a == nil && b == nil }
        return RGBA(a).near(RGBA(b))
    }
}
