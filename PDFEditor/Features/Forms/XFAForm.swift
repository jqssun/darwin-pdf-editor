import Foundation
import PDFKit
import SwiftUI

/// datasets kept in sync with acroform values on save
struct XFAForm {
    enum Kind {
        case hybrid, dynamic
    }

    let kind: Kind
    let datasets: Int?
    private let template: XMLElement?
    private let data: XMLDocument?

    init?(_ reader: PDFFileReader) {
        let xfa = reader.resolve(reader.dict(reader.dict(reader.trailer["Root"])["AcroForm"])["XFA"])
        var packets: [String: Data] = [:]
        var refs: [String: Int] = [:]
        if let items = xfa.array {
            for pair in stride(from: 0, to: items.count - 1, by: 2) {
                guard let name = reader.resolve(items[pair]).text, let body = try? reader.decoded(items[pair + 1]) else { continue }
                packets[name] = body
                if case let .ref(num, _) = items[pair + 1] { refs[name] = num }
            }
        } else if let whole = try? reader.decoded(xfa), let xdp = try? XMLDocument(data: whole) {
            for case let packet as XMLElement in xdp.rootElement()?.children ?? [] {
                packets[packet.localName ?? ""] = Data(packet.xmlString.utf8)
            }
        } else {
            return nil
        }
        let config = packets["config"].flatMap { try? XMLDocument(data: $0) }?.rootElement()
        let render = config?.path("acrobat", "acrobat7", "dynamicRender")?.stringValue
        kind = render?.trimmingCharacters(in: .whitespacesAndNewlines) == "required" ? .dynamic : .hybrid
        datasets = refs["datasets"]
        template = packets["template"].flatMap { try? XMLDocument(data: $0) }?.rootElement()
        data = packets["datasets"].flatMap { try? XMLDocument(data: $0, options: .nodePreserveAll) }
    }

    var canSave: Bool {
        datasets != nil && data != nil
    }

    static func synced(_ file: Data) -> Data {
        guard file.range(of: Data("/XFA".utf8)) != nil, let reader = try? PDFFileReader(data: file),
              let form = XFAForm(reader),
              let num = form.datasets,
              let root = form.data?.rootElement(), let bound = form._bound(reader) else { return file }
        var changed = false
        for item in bound {
            guard let value = item.field.xfaValue(item.node) else { continue }
            changed = item.data.store(value) || changed
        }
        guard changed else { return file }
        let packet = Data(root.xmlString(options: .nodePreserveAll).utf8)
        return reader.appending([(num, .stream(["Filter": .name("FlateDecode")], PDFFileReader.deflate(packet)))], to: file)
    }

    /// acroform values held by datasets
    func acroValues(_ reader: PDFFileReader) -> [String: XFAValue] {
        (_bound(reader) ?? []).filter { !$0.created }.reduce(into: [:]) { out, item in
            out[item.field.name] = item.field.acroValue(item.node, stored: item.data.stored)
        }
    }

    private func _bound(_ reader: PDFFileReader) -> [_Bound]? {
        guard kind == .hybrid, let template,
              let xml = data?.rootElement()?.elements(forLocalName: "data", uri: XMLElement.dataURI).first else { return nil }
        var binder = _Binder(data: xml)
        binder.walk(template, path: "")
        return _AcroField.all(reader).compactMap { field in
            (binder.fields[field.name] ?? binder.fields[_Binder.loose(field.name)]).map { bound in
                _Bound(field: field, node: bound.node, data: bound.data, created: binder.created.contains(ObjectIdentifier(bound.data)))
            }
        }
    }
}

private struct _Bound {
    let field: _AcroField
    let node: XMLElement
    let data: XMLElement
    let created: Bool
}

enum XFAValue: Equatable {
    case text(String)
    case list([String])
}

private struct _AcroField {
    let name: String
    let type: String?
    let flags: Int
    let value: PDFValue
    let onStates: [String]

    static func all(_ reader: PDFFileReader) -> [_AcroField] {
        var out: [_AcroField] = []
        func walk(_ kids: [PDFValue], prefix: String, inherited: [String: PDFValue], depth: Int) {
            guard depth < 32 else { return }
            for kid in kids {
                let dict = reader.dict(kid)
                guard let part = reader.resolve(dict["T"]).text else { continue }
                let name = prefix.isEmpty ? part : prefix + "." + part
                var carried = inherited
                for key in ["FT", "Ff", "V"] {
                    if let value = dict[key] { carried[key] = reader.resolve(value) }
                }
                let kids = reader.resolve(dict["Kids"]).array ?? []
                let children = kids.map { reader.dict($0) }
                if children.contains(where: { $0["T"] != nil }) {
                    walk(kids, prefix: name, inherited: carried, depth: depth + 1)
                    continue
                }
                let states = (children.isEmpty ? [dict] : children).map { widget in
                    reader.dict(reader.dict(widget["AP"])["N"]).keys.first { $0 != FormField.off } ?? ""
                }
                out.append(_AcroField(
                    name: name,
                    type: carried["FT"]?.name,
                    flags: carried["Ff"]?.int ?? 0,
                    value: carried["V"] ?? .null,
                    onStates: states
                ))
            }
        }
        walk(
            reader.resolve(reader.dict(reader.dict(reader.trailer["Root"])["AcroForm"])["Fields"]).array ?? [],
            prefix: "",
            inherited: [:],
            depth: 0
        )
        return out
    }

    func acroValue(_ node: XMLElement, stored: XFAValue) -> XFAValue? {
        let text = if case let .text(text) = stored { text } else { "" }
        switch type {
        case "Tx":
            return .text(text)
        case "Btn" where flags & (1 << 16) == 0:
            if node.localName == "exclGroup" {
                let items = node.elements(forLocalName: "field", uri: node.uri).map(\.items.first)
                guard let index = items.firstIndex(of: text), onStates.indices.contains(index) else { return .text(FormField.off) }
                return .text(onStates[index])
            }
            return .text(text == node.items.first ?? "1" ? onStates.first ?? FormField.off : FormField.off)
        case "Ch":
            if case .list = stored { return stored }
            return node.multiSelect ? .list(text.isEmpty ? [] : [text]) : .text(text)
        default:
            return nil
        }
    }

    func xfaValue(_ node: XMLElement) -> XFAValue? {
        let text = value.name ?? value.text
        switch type {
        case "Tx":
            let string = text ?? ""
            guard node.ui == "numericEdit" else { return .text(string) }
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            return .text(Double(trimmed).map { PDFValue.format($0) } ?? trimmed)
        case "Btn" where flags & (1 << 16) == 0:
            if node.localName == "exclGroup" {
                guard let text, text != FormField.off, let index = onStates.firstIndex(of: text) else { return .text("") }
                let items = node.elements(forLocalName: "field", uri: node.uri)
                return .text(items.indices.contains(index) ? items[index].items.first ?? "" : "")
            }
            let items = node.items
            let on = text.map { $0 != FormField.off } ?? false
            return .text(on ? items.first ?? "1" : items.count > 1 ? items[1] : "0")
        case "Ch":
            let values = value.array?.compactMap(\.text) ?? text.map { [$0] } ?? []
            return node.multiSelect ? .list(values) : .text(values.first ?? "")
        default:
            return nil
        }
    }
}

private struct _Binder {
    private static let containers: Set = ["subform", "subformSet", "area", "exclGroup", "field", "pageSet", "pageArea"]
    private let root: XMLElement
    private var bound = Set<ObjectIdentifier>()
    private(set) var created = Set<ObjectIdentifier>()
    private(set) var fields: [String: (node: XMLElement, data: XMLElement)] = [:]

    init(data: XMLElement) {
        root = data
    }

    static func loose(_ name: String) -> String {
        name.split(separator: ".").filter { !$0.hasPrefix("#") }.joined(separator: ".")
    }

    mutating func walk(_ node: XMLElement, path: String) {
        for subform in node.elements(forLocalName: "subform", uri: node.uri) {
            let name = "\(subform.attribute(forName: "name")?.stringValue ?? "#subform")[0]"
            let record = root.children?.compactMap { $0 as? XMLElement }.first ?? _append(subform.som ?? "form", to: root)
            _walk(subform, path: path.isEmpty ? name : path + "." + name, data: record)
        }
    }

    private mutating func _walk(_ node: XMLElement, path: String, data: XMLElement) {
        let children = (node.children ?? []).compactMap { $0 as? XMLElement }.filter { Self.containers.contains($0.localName ?? "") }
        var counts: [String: Int] = [:]
        for child in children.filter({ $0.localName != "pageSet" }) + children.filter({ $0.localName == "pageSet" }) {
            let som = child.som ?? "#" + (child.localName ?? "")
            let name = "\(path).\(som)[\(counts[som, default: 0])]"
            counts[som, default: 0] += 1
            switch child.localName {
            case "field", "exclGroup":
                guard let value = _bind(child, in: data) else { continue }
                fields[name] = (child, value)
                if fields[Self.loose(name)] == nil { fields[Self.loose(name)] = (child, value) }
            case "subform":
                _walk(child, path: name, data: child.som == nil || child.match == "none" ? data : _bind(child, in: data) ?? data)
            default:
                _walk(child, path: name, data: data)
            }
        }
    }

    private mutating func _bind(_ node: XMLElement, in data: XMLElement) -> XMLElement? {
        switch node.match {
        case "none":
            return nil
        case "dataRef":
            return node.bindRef.map { _resolve($0, from: data) }
        case "global":
            guard let name = node.som else { return nil }
            return _descendant(named: name, in: root) ?? _append(name, to: root.children?.compactMap { $0 as? XMLElement }.first ?? root)
        default:
            guard let name = node.som else { return nil }
            let free = (data.children ?? []).compactMap { $0 as? XMLElement }
                .first { $0.localName == name && !bound.contains(ObjectIdentifier($0)) }
            let target = free ?? _append(name, to: data)
            bound.insert(ObjectIdentifier(target))
            return target
        }
    }

    private mutating func _resolve(_ ref: String, from data: XMLElement) -> XMLElement {
        var parts = ref.split(separator: ".").map(String.init)
        var current: XMLElement = switch parts.first {
        case "$record": root.children?.compactMap { $0 as? XMLElement }.first ?? root
        case "$data": root
        default: data
        }
        if parts.first?.hasPrefix("$") == true { parts.removeFirst() }
        for part in parts {
            let name = String(part.prefix { $0 != "[" })
            let index = Int(part.drop { $0 != "[" }.dropFirst().prefix { $0 != "]" }) ?? 0
            let matches = (current.children ?? []).compactMap { $0 as? XMLElement }.filter { $0.localName == name }
            current = matches.indices.contains(index) ? matches[index] : _append(name, to: current)
        }
        return current
    }

    private func _descendant(named name: String, in element: XMLElement) -> XMLElement? {
        for child in (element.children ?? []).compactMap({ $0 as? XMLElement }) {
            if child.localName == name { return child }
            if let found = _descendant(named: name, in: child) { return found }
        }
        return nil
    }

    private mutating func _append(_ name: String, to parent: XMLElement) -> XMLElement {
        let element = XMLElement(name: name)
        parent.addChild(element)
        created.insert(ObjectIdentifier(element))
        return element
    }
}

private extension XMLElement {
    static let dataURI = "http://www.xfa.org/schema/xfa-data/1.0/"

    var som: String? {
        attribute(forName: "name")?.stringValue
    }

    var match: String? {
        _child("bind")?.attribute(forName: "match")?.stringValue
    }

    var bindRef: String? {
        _child("bind")?.attribute(forName: "ref")?.stringValue
    }

    var ui: String? {
        (_child("ui")?.children ?? []).compactMap { $0 as? XMLElement }.first?.localName
    }

    var items: [String] {
        let lists = (children ?? []).compactMap { $0 as? XMLElement }.filter { $0.localName == "items" }
        let saved = lists.first { $0.attribute(forName: "save")?.stringValue == "1" } ?? lists.first
        return (saved?.children ?? []).compactMap { $0 as? XMLElement }.map(\.stringValue).compactMap(\.self)
    }

    var multiSelect: Bool {
        (_child("ui")?.children ?? []).compactMap { $0 as? XMLElement }
            .contains { $0.localName == "choiceList" && $0.attribute(forName: "open")?.stringValue == "multiSelect" }
    }

    func path(_ names: String...) -> XMLElement? {
        names.reduce(self as XMLElement?) { node, name in node?._child(name) }
    }

    var stored: XFAValue {
        let values = (children ?? []).compactMap { $0 as? XMLElement }
        guard !values.isEmpty, values.allSatisfy({ $0.localName == "value" }) else { return .text(stringValue ?? "") }
        return .list(values.map { $0.stringValue ?? "" })
    }

    /// true when value changed
    func store(_ value: XFAValue) -> Bool {
        let value = value == .list([]) ? .text("") : value
        guard stored != value else { return false }
        setChildren(nil)
        switch value {
        case let .text(text): stringValue = text
        case let .list(items): items.forEach { addChild(XMLElement(name: "value", stringValue: $0)) }
        }
        return true
    }

    private func _child(_ name: String) -> XMLElement? {
        (children ?? []).compactMap { $0 as? XMLElement }.first { $0.localName == name }
    }
}

extension XFAForm {
    enum Notice {
        case dynamic, unsaved
    }

    /// dynamic needs acrobat
    static func open(_ document: PDFDocument) -> (notice: Notice?, values: [String: XFAValue]) {
        var form: CGPDFDictionaryRef?, xfa: CGPDFObjectRef?
        guard let catalog = document.documentRef?.catalog, CGPDFDictionaryGetDictionary(catalog, "AcroForm", &form), let form,
              CGPDFDictionaryGetObject(form, "XFA", &xfa), let sourced = document as? SourcedDocument,
              let reader = try? PDFFileReader(data: sourced.source, password: sourced.password), let xfa = XFAForm(reader)
        else { return (
            nil,
            [:]
        ) }
        if xfa.kind == .dynamic { return (.dynamic, [:]) }
        return (xfa.canSave ? nil : .unsaved, xfa.acroValues(reader))
    }
}

extension FormField {
    func load(_ xfa: XFAValue) -> Bool {
        switch xfa {
        case let .text(text):
            guard value != text else { return false }
            apply(text)
        case let .list(items):
            let indices = items.compactMap { widgets.first?.optionIndex(of: $0) }.sorted()
            guard indices != selection else { return false }
            select(indices)
        }
        return true
    }
}

struct XFABinding: ViewModifier {
    let editor: DocumentEditor?
    @State private var notice: XFAForm.Notice?

    func body(content: Content) -> some View {
        content
            .task(id: editor.map(ObjectIdentifier.init)) {
                guard let editor else { return }
                let opened = XFAForm.open(editor.document)
                for field in FormField.all(in: editor.document) where opened.values[field.name].map(field.load) == true {
                    field.pages.forEach(editor.redraw)
                }
                notice = opened.notice
            }
            .alert(
                notice == .dynamic ? "Dynamic XFA Form" : "Warning",
                isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } }),
                presenting: notice
            ) { _ in
                Button("OK") {}
            } message: { notice in
                switch notice {
                case .dynamic: Text("This dynamic XFA form can only be shown and filled in Adobe Acrobat or Adobe Reader.")
                case .unsaved: Text("Form data can't be saved in this file's XFA structure. Re-save it in Adobe LiveCycle Designer.")
                }
            }
    }
}
