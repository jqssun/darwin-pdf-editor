import Foundation

struct FormActions: Equatable {
    static let fieldTriggers: Set = ["K", "F", "V", "C"]
    private static let widgetTriggers = ["Fo", "Bl", "D", "U", "E", "X"]
    private static let sources: Set = ["AA", "A", "S", "JS", "Names", "OpenAction", "CO", "Fields", "Kids"]

    private(set) var document: [String] = []
    private(set) var fields: [Field: [String: String]] = [:]
    private(set) var widgets: [Annot: [String: String]] = [:]
    private(set) var order: [Field] = []

    var isEmpty: Bool {
        document.isEmpty && fields.isEmpty && widgets.isEmpty
    }

    init(doc: Doc) {
        let store = doc.store
        for (_, action) in doc.names("JavaScript").all {
            Self.source(of: action, store).map { document.append($0) }
        }
        Self.source(of: store.catalog["OpenAction"], store).map { document.append($0) }
        Self.source(of: store.lookup(doc.page(at: 0)?.ref, "AA", "O"), store).map { document.append($0) }
        for field in doc.fields {
            var triggers: [String: String] = [:]
            for node in [field.ref] + field.widgets.map(\.ref) {
                let aa = store.dict(store.dict(node)["AA"])
                for trigger in Self.fieldTriggers where triggers[trigger] == nil {
                    triggers[trigger] = Self.source(of: aa[trigger], store)
                }
            }
            if !triggers.isEmpty { fields[field] = triggers }
            for widget in field.widgets {
                let aa = store.dict(widget.dict["AA"])
                var actions: [String: String] = [:]
                for trigger in Self.widgetTriggers {
                    actions[trigger] = Self.source(of: aa[trigger], store)
                }
                actions["A"] = Self.source(of: widget.dict["A"], store)
                if !actions.isEmpty { widgets[widget] = actions }
            }
        }
        order = store.array(store.dict(doc.acroForm)["CO"]).compactMap { $0.ref.map { Field(num: $0, doc: doc) } }
    }

    static func affects(_ value: PDFValue?) -> Bool {
        value?.dict.map { !sources.isDisjoint(with: $0.keys) } ?? false
    }

    func script(_ trigger: String, field: Field) -> String? {
        fields[field]?[trigger]
    }

    func script(_ trigger: String, widget: Annot) -> String? {
        widgets[widget]?[trigger]
    }

    mutating func set(_ trigger: String, script: String, field: Field) {
        guard !Self.fieldTriggers.contains(trigger) else {
            fields[field, default: [:]][trigger] = script
            return
        }
        for widget in field.widgets {
            widgets[widget, default: [:]][trigger] = script
        }
    }

    static func source(of action: PDFValue?, _ store: PDFStore, depth: Int = 0) -> String? {
        let info = store.dict(action)
        guard !info.isEmpty else { return nil }
        var parts: [String] = []
        if store.resolve(info["S"]).name == "JavaScript", let script = _text(info["JS"], store) {
            parts.append(script)
        }
        if depth < 8 {
            let next = store.resolve(info["Next"])
            parts += (next.array ?? (next.dict == nil ? [] : [next])).compactMap { source(of: $0, store, depth: depth + 1) }
        }
        return parts.isEmpty ? nil : parts.joined(separator: "\n")
    }

    private static func _text(_ value: PDFValue?, _ store: PDFStore) -> String? {
        let resolved = store.resolve(value)
        if case .stream = resolved { return (try? store.decoded(resolved)).flatMap { PDFValue.string($0).text } }
        return resolved.text
    }
}
