import Foundation

enum MCPScripts {
    static func script(_ source: String) -> PDFValue {
        .dict(["S": .name("JavaScript"), "JS": .text(source)])
    }

    static func changes(_ json: JSON, triggers: [String], actions store: PDFStore? = nil) throws -> [String: PDFValue?] {
        guard let entries = json.isNull ? Dictionary(uniqueKeysWithValues: triggers.map { ($0, JSON.null) }) : json.object else {
            throw MCPError("AA must look like {\"\(triggers[0])\": \"app.alert('text');\"}")
        }
        return try entries.reduce(into: [:]) { out, entry in
            guard triggers.contains(entry.key) else { throw MCPError("unknown trigger \(entry.key) (allowed: \(triggers.joined(separator: ", ")))") }
            if let source = entry.value.string {
                out.updateValue(script(source), forKey: entry.key)
            } else if let store, entry.value.object != nil {
                out.updateValue(try MCPDest.action(entry.value, in: store, key: "AA \(entry.key)"), forKey: entry.key)
            } else {
                guard entry.value.isNull else { throw MCPError("AA \(entry.key) must be JavaScript\(store == nil ? "" : ", an action (qpdf JSON)") or null") }
                out.updateValue(nil, forKey: entry.key)
            }
        }
    }

    static func merged(_ changes: [String: PDFValue?], into aa: [String: PDFValue]) -> PDFValue? {
        var aa = aa
        for (trigger, action) in changes { aa[trigger] = action }
        return aa.isEmpty ? nil : .dict(aa)
    }
}
