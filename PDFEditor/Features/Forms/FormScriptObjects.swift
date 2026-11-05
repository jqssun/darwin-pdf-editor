#if os(macOS)
import AppKit
#else
import UIKit
#endif
@preconcurrency import JavaScriptCore

extension FormScripts {
    private typealias Getter = @MainActor (FormScripts, Field) -> Any?
    private typealias Setter = @MainActor (FormScripts, Field, JSValue) -> Void
    private typealias Method = @MainActor (FormScripts, Field, [Any]) -> Any?

    private static let styles = ["S": "solid", "D": "dashed", "B": "beveled", "I": "inset", "U": "underline"]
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
        "type": { _, field in field.kind.flatMap { kinds[$0] } },
        "value": { _, field in
            guard !field.isButton, let number = number(field.string) else { return field.string }
            return number
        },
        "valueAsString": { _, field in field.string },
        "defaultValue": { _, field in field.defaultString },
        "charLimit": { _, field in field.maxLength ?? 0 },
        "readonly": { _, field in field.isReadOnly },
        "required": { _, field in field.flags.contains(.required) },
        "userName": { _, field in field.alternateName ?? "" },
        "hidden": { _, field in field.widgets.first?.flags.contains(.hidden) == true },
        "print": { _, field in field.widgets.first?.flags.contains(.print) == true },
        "display": { _, field in _display(field.widgets.first?.flags ?? []) },
        "numItems": { _, field in field.options.count },
        "page": { _, field in
            let pages = field.widgets.compactMap { $0.page?.index }
            return pages.count == 1 ? pages[0] as Any : pages
        },
        "fillColor": { _, field in _color(field.widgets.first.flatMap { field.store.resolve(_mk($0)["BG"]).numbers }) },
        "strokeColor": { _, field in _color(field.widgets.first.flatMap { field.store.resolve(_mk($0)["BC"]).numbers }) },
        "lineWidth": { _, field in Double(field.widgets.first?.borderWidth ?? 1) },
        "textColor": { _, field in _color(_appearance(field).components) },
        "textFont": { _, field in
            let name = _appearance(field).font
            return field.store.lookup(field.inherited("DR"), "Font", name, "BaseFont").name ?? name
        },
        "textSize": { _, field in Double(_appearance(field).size) },
        "rect": { _, field in
            let rect = field.widgets.first?.rect ?? .zero
            return [rect.minX, rect.maxY, rect.maxX, rect.minY].map(Double.init)
        },
        "currentValueIndices": { _, field in field.options.firstIndex { $0.export == field.string } ?? -1 },
        "borderStyle": { _, field in
            styles[field.widgets.first.flatMap { field.store.resolve(field.store.dict($0.dict["BS"])["S"]).name } ?? "S"] ?? "solid"
        }
    ]

    private static let setters: [String: Setter] = [
        "value": { scripts, field, value in scripts.assign(field, text(value)) },
        "charLimit": { _, field, value in
            let limit = Int(value.toInt32())
            field.maxLength = limit > 0 ? limit : nil
        },
        "readonly": { _, field, value in _flag(field, .readOnly, value.toBool()) },
        "required": { _, field, value in _flag(field, .required, value.toBool()) },
        "userName": { _, field, value in field.alternateName = text(value) },
        "hidden": { _, field, value in _flags(field) { $0 = value.toBool() ? $0.union(.hidden) : $0.subtracting(.hidden) } },
        "print": { _, field, value in _flags(field) { $0 = value.toBool() ? $0.union(.print) : $0.subtracting(.print) } },
        "display": { _, field, value in
            let bits = Annot.Flags(rawValue: [4, 2, 0, 36][min(max(Int(value.toInt32()), 0), 3)])
            _flags(field) { $0 = $0.subtracting([.hidden, .print, .noView]).union(bits) }
        },
        "fillColor": { _, field, value in _characteristic(field, "BG", value) },
        "strokeColor": { _, field, value in _characteristic(field, "BC", value) },
        "lineWidth": { _, field, value in _border(field) { $0["W"] = .real(value.toDouble()) } },
        "textColor": { _, field, value in
            guard let parts = _components(value), !parts.isEmpty else { return }
            _appearance(field) { $0.components = parts }
        },
        "textFont": { scripts, field, value in
            guard let name = scripts._font(text(value)) else { return }
            _appearance(field) { $0.font = name }
        },
        "textSize": { _, field, value in
            guard value.toDouble() >= 0 else { return }
            _appearance(field) { $0.size = CGFloat(value.toDouble()) }
        },
        "rect": { _, field, value in
            let numbers = value.toArray()?.compactMap { ($0 as? NSNumber)?.doubleValue } ?? []
            guard numbers.count == 4 else { return }
            field.widgets
                .forEach { $0.rect = CGRect(corners: CGPoint(x: numbers[0], y: numbers[1]), CGPoint(x: numbers[2], y: numbers[3])) }
        },
        "currentValueIndices": { scripts, field, value in
            let index = (value.toArray()?.first as? NSNumber)?.intValue ?? Int(value.toInt32())
            let options = field.options
            guard options.indices.contains(index) else { return }
            scripts.assign(field, options[index].export)
        },
        "borderStyle": { _, field, value in
            guard let style = styles.first(where: { $0.value == text(value) })?.key else { return }
            _border(field) { $0["S"] = .name(style) }
        }
    ]

    private static let methods: [String: Method] = [
        "getItemAt": { _, field, args in
            let options = field.options
            let index = (args.first as? NSNumber)?.intValue ?? 0
            let item = options.indices.contains(index) ? options[index] : index < 0 ? options.last : nil
            return args.count > 1 && (args[1] as? Bool) == false ? item?.display : item?.export
        },
        "insertItemAt": { _, field, args in
            guard let name = args.first.map({ "\($0)" }) else { return nil }
            let export = args.count > 1 ? args[1] as? String ?? name : name
            let index = (args.count > 2 ? args[2] as? NSNumber : nil)?.intValue ?? 0
            var options = field.options
            options.insert((export: export, display: name), at: min(max(index, 0), options.count))
            field.options = options
            return nil
        },
        "deleteItemAt": { _, field, args in
            let index = (args.first as? NSNumber)?.intValue ?? field.options.firstIndex { $0.export == field.string } ?? -1
            field.options = field.options.enumerated().filter { $0.offset != index }.map(\.element)
            return nil
        },
        "clearItems": { _, field, _ in
            field.options = []
            return nil
        },
        "setItems": { _, field, args in
            field.options = (args.first as? [Any] ?? []).map { item -> (export: String, display: String) in
                guard let pair = item as? [Any], let name = pair.first.map({ "\($0)" }) else { return ("\(item)", "\(item)") }
                return (pair.count > 1 ? "\(pair[1])" : name, name)
            }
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
        "buttonGetCaption": { _, field, _ in field.widgets.first.flatMap { field.store.resolve(_mk($0)["CA"]).text } ?? "" },
        "buttonSetCaption": { _, field, args in
            let caption = args.first.map { PDFValue.text("\($0)") }
            _edit(field, "MK") { $0["CA"] = caption }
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
            let fields = list.map { $0.flatMap { group("\($0)") } } ?? names.compactMap(field)
            for field in fields {
                field.reset()
            }
        default:
            break
        }
        return jsValue(nil)
    }

    func docProperty(_ prop: String) -> JSValue {
        #if os(macOS)
        let url = (editor?.host as? NSView)?.window.flatMap { NSDocumentController.shared.document(for: $0)?.fileURL }
        #else
        let url = (editor?.host as? UIView).flatMap { view in
            sequence(first: view as UIResponder, next: \.next).lazy.compactMap { $0 as? ReaderController }.first
        }?.model.fileURL
        #endif
        let values: [String: Any] = [
            "calculate": calculate, "documentFileName": url?.lastPathComponent ?? "", "external": false,
            "numPages": doc.pageCount, "pageNum": currentPage, "numFields": names.count, "URL": url?.absoluteString ?? ""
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

    private func _font(_ base: String) -> String? {
        let store = doc.store
        let fonts = store.dict(store.lookup(doc.acroForm, "DR", "Font"))
        guard let postScript = FontResource.postScriptName(base) else { return nil }
        if let found = fonts.keys.sorted().first(where: { [base, postScript].contains(store.lookup(fonts[$0], "BaseFont").name) }) {
            return found
        }
        let stem = String(base.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) && $0.isASCII })
        guard !stem.isEmpty,
              let name = sequence(first: 0, next: { $0 + 1 }).lazy.map({ $0 == 0 ? stem : stem + String($0) })
              .first(where: { fonts[$0] == nil })
        else { return nil }
        doc.addFont(name, base: base)
        return store.lookup(doc.acroForm, "DR", "Font", name) == .null ? nil : name
    }

    private static func _mk(_ widget: Annot) -> [String: PDFValue] {
        widget.store.dict(widget.dict["MK"])
    }

    private static func _appearance(_ field: Field) -> DefaultAppearance {
        DefaultAppearance(field.widgets.first?.defaultAppearance ?? field.defaultAppearance)
    }

    private static func _appearance(_ field: Field, _ change: (inout DefaultAppearance) -> Void) {
        for widget in field.widgets {
            var appearance = DefaultAppearance(widget.defaultAppearance ?? field.defaultAppearance)
            change(&appearance)
            widget.defaultAppearance = appearance.string
            field.doc.addFont(appearance.font)
        }
    }

    private static func _edit(_ field: Field, _ key: String, _ change: (inout [String: PDFValue]) -> Void) {
        for widget in field.widgets {
            if let ref = widget.dict[key], ref.ref != nil {
                widget.store.update(ref, change)
            } else {
                var entries = widget.store.dict(widget.dict[key])
                change(&entries)
                widget[key] = .dict(entries)
            }
        }
    }

    private static func _characteristic(_ field: Field, _ key: String, _ value: JSValue) {
        guard let parts = _components(value) else { return }
        _edit(field, "MK") { $0[key] = parts.isEmpty ? nil : .array(parts.map { .real($0) }) }
    }

    private static func _border(_ field: Field, _ change: (inout [String: PDFValue]) -> Void) {
        _edit(field, "BS") { entries in
            entries["Type"] = .name("Border")
            change(&entries)
        }
    }

    private static func _flag(_ field: Field, _ flag: Field.Flags, _ on: Bool) {
        if on { field.flags.insert(flag) } else { field.flags.remove(flag) }
    }

    private static func _flags(_ field: Field, _ change: (inout Annot.Flags) -> Void) {
        for widget in field.widgets {
            var flags = widget.flags
            change(&flags)
            if flags != widget.flags { widget.flags = flags }
        }
    }

    private static func _display(_ flags: Annot.Flags) -> Int {
        flags.contains(.hidden) ? 1 : flags.contains(.noView) ? 3 : flags.contains(.print) ? 0 : 2
    }

    private static func _color(_ parts: [Double]?) -> [Any] {
        let parts = parts ?? []
        return switch parts.count {
        case 1: ["G"] + parts
        case 3: ["RGB"] + parts
        case 4: ["CMYK"] + parts
        default: ["T"]
        }
    }

    private static func _components(_ value: JSValue) -> [Double]? {
        guard let array = value.toArray(), let space = array.first as? String else { return nil }
        let parts = array.dropFirst().map { ($0 as? NSNumber)?.doubleValue ?? 0 }
        let count = ["T": 0, "G": 1, "RGB": 3, "CMYK": 4][space]
        guard let count, parts.count >= count else { return nil }
        return Array(parts.prefix(count))
    }
}
