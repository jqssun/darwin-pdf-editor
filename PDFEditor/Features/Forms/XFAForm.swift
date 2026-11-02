import Foundation
import SwiftUI

struct XFAForm {
    enum Kind {
        case hybrid, dynamic
    }

    enum Notice {
        case dynamic, unsaved
    }

    let kind: Kind
    let datasets: Int?
    private let template: XMLElement?
    private let data: XMLDocument?

    init?(_ doc: Doc) {
        let store = doc.store
        let xfa = store.resolve(store.dict(doc.acroForm)["XFA"])
        var packets: [String: Data] = [:]
        var refs: [String: Int] = [:]
        if let items = xfa.array {
            for pair in stride(from: 0, to: items.count - 1, by: 2) {
                guard let name = store.resolve(items[pair]).text, let body = try? store.decoded(items[pair + 1]) else { continue }
                packets[name] = body
                if let num = items[pair + 1].ref { refs[name] = num }
            }
        } else if let whole = try? store.decoded(xfa), let xdp = try? XMLDocument(data: whole) {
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

    static func open(_ doc: Doc) -> Notice? {
        guard let form = XFAForm(doc) else { return nil }
        guard form.kind == .hybrid else { return .dynamic }
        for (field, value) in form.acroValues(doc) {
            field.load(value)
        }
        doc.preparers.append { XFAForm($0)?.sync($0) }
        return form.canSave ? nil : .unsaved
    }

    func sync(_ doc: Doc) {
        guard let num = datasets, let root = data?.rootElement(), let bound = _bound(doc) else { return }
        var changed = false
        for item in bound {
            guard let value = item.field.xfaValue(item.node) else { continue }
            changed = item.data.store(value) || changed
        }
        guard changed else { return }
        doc.store.set(num, .flate(Data(root.xmlString(options: .nodePreserveAll).utf8)))
    }

    func acroValues(_ doc: Doc) -> [Field: XFAValue] {
        (_bound(doc) ?? []).filter { !$0.created }.reduce(into: [:]) { out, item in
            out[item.field] = item.field.acroValue(item.node, stored: item.data.stored)
        }
    }

    private func _bound(_ doc: Doc) -> [_Bound]? {
        guard kind == .hybrid, let template,
              let xml = data?.rootElement()?.elements(forLocalName: "data", uri: XMLElement.dataURI).first else { return nil }
        var binder = _Binder(data: xml)
        binder.walk(template, path: "")
        return doc.fields.compactMap { field in
            (binder.fields[field.name] ?? binder.fields[_Binder.loose(field.name)]).map { bound in
                _Bound(field: field, node: bound.node, data: bound.data, created: binder.created.contains(ObjectIdentifier(bound.data)))
            }
        }
    }
}

private struct _Bound {
    let field: Field
    let node: XMLElement
    let data: XMLElement
    let created: Bool
}

enum XFAValue: Equatable {
    case text(String)
    case list([String])
}

private extension Field {
    var widgetStates: [String] {
        widgets.map { $0.onState ?? "" }
    }

    func acroValue(_ node: XMLElement, stored: XFAValue) -> XFAValue? {
        let text = if case let .text(text) = stored { text } else { "" }
        switch kind {
        case .text:
            return .text(text)
        case .checkbox, .radio:
            let states = widgetStates
            if node.localName == "exclGroup" {
                let items = node.elements(forLocalName: "field", uri: node.uri).map(\.items.first)
                guard let index = items.firstIndex(of: text), states.indices.contains(index) else { return .text(Field.off) }
                return .text(states[index])
            }
            return .text(text == node.items.first ?? "1" ? states.first ?? Field.off : Field.off)
        case .combo, .list:
            if case .list = stored { return stored }
            return node.multiSelect ? .list(text.isEmpty ? [] : [text]) : .text(text)
        default:
            return nil
        }
    }

    func xfaValue(_ node: XMLElement) -> XFAValue? {
        switch kind {
        case .text:
            guard node.ui == "numericEdit" else { return .text(string) }
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            return .text(Double(trimmed).map { PDFValue.format($0) } ?? trimmed)
        case .checkbox, .radio:
            let on = string != Field.off
            if node.localName == "exclGroup" {
                guard on, let index = widgetStates.firstIndex(of: string) else { return .text("") }
                let items = node.elements(forLocalName: "field", uri: node.uri)
                return .text(items.indices.contains(index) ? items[index].items.first ?? "" : "")
            }
            let items = node.items
            return .text(on ? items.first ?? "1" : items.count > 1 ? items[1] : "0")
        case .combo, .list:
            let options = options
            let values = kind == .list ? selection.map { options[$0].export } : [string].filter { !$0.isEmpty }
            return node.multiSelect ? .list(values) : .text(values.first ?? "")
        default:
            return nil
        }
    }

    func load(_ xfa: XFAValue) {
        switch xfa {
        case let .text(text):
            if string != text { fill(text) }
        case let .list(items):
            let options = options
            let indices = items.compactMap { item in options.firstIndex { $0.export == item } }.sorted()
            if indices != selection { select(indices) }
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

struct XFABinding: ViewModifier {
    let editor: DocumentEditor?
    @State private var notice: XFAForm.Notice?

    func body(content: Content) -> some View {
        content
            .task(id: editor.map(ObjectIdentifier.init)) {
                notice = editor?.formFiller.notice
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
