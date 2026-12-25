import Foundation

extension MCPTool {
    static let threads = MCPTool(
        name: "Threads",
        description: "Article threads. A thread is a series of areas (beads) in reading order.",
        input: MCPSchema.object([
            "op": MCPSchema.string(oneOf: ["insert", "delete"]),
            "obj": MCPSchema.objects(""),
            "I": MCPThreads.info.schema,
            "beads": MCPSchema.array(
                MCPSchema.object(["page": MCPSchema.page, "R": MCPSchema.array(["type": "number"], count: 4)], required: ["page", "R"]),
                "e.g. [{\"page\": 0, \"R\": [0, 0, 100, 100]}, {\"page\": 1, \"R\": [0, 0, 100, 100]}]"
            )
        ])
    ) { document, input in
        let doc = try document.editor().doc
        switch try input.string("op") {
        case nil:
            try input.plain()
        case "insert":
            guard let list = try input.value("beads", "an array of objects with page and R", \.array), !list.isEmpty else { throw MCPError("beads is missing") }
            let beads = try list.map { item -> (page: Page, rect: CGRect) in
                guard let values = item.object else { throw MCPError("a bead needs page and R") }
                let bead = MCPInput(values: values)
                guard let rect = try bead.rect("R") else { throw MCPError("R must be [llx lly urx ury]") }
                return (try document.page(bead).page, rect)
            }
            try document.perform(String(localized: "Add Article")) { editor in
                try MCPThreads.add(beads, info: input.values["I"], in: editor.store)
            }
        case "delete":
            guard let nums = try document.objects(input) else { throw MCPError("obj is missing") }
            let listed = MCPThreads.all(doc.store).compactMap(\.ref)
            if let bad = nums.first(where: { !listed.contains($0) }) { throw MCPError("object \(bad) is not a thread") }
            try document.perform(String(localized: "Delete")) { editor in MCPThreads.remove(nums, from: editor.store) }
        case let op?:
            throw MCPError("unknown op \(op)")
        }
        return .json(MCPThreads.list(document, doc))
    }
}

enum MCPThreads {
    static let info = MCPKey("I", .dict(["Title", "Author", "Subject", "Keywords"].map { MCPKey($0, .text, "") }), "")

    static func all(_ store: PDFStore) -> [PDFValue] {
        store.array(store.catalog["Threads"])
    }

    static func add(_ beads: [(page: Page, rect: CGRect)], info json: JSON?, in store: PDFStore) throws {
        let entries = try json.flatMap { try info.value($0, in: store) }
        let thread = store.add(.dict(["Type": .name("Thread")]))
        let refs = beads.map { _ in store.add(.null) }
        for (index, bead) in beads.enumerated() {
            guard let num = refs[index].ref else { continue }
            store.set(num, .dict([
                "Type": .name("Bead"), "T": thread, "P": bead.page.ref, "R": .rect(bead.rect),
                "N": refs[(index + 1) % refs.count], "V": refs[(index + refs.count - 1) % refs.count]
            ]))
            store.update(bead.page.ref) { $0["B"] = .array(store.array($0["B"]) + [refs[index]]) }
        }
        store.update(thread) { dict in
            dict["F"] = refs[0]
            if let entries { dict["I"] = entries }
        }
        _set(all(store) + [thread], in: store)
    }

    static func remove(_ nums: [Int], from store: PDFStore) {
        let gone = Set(nums.flatMap { _beads(store.ref($0), store) }.compactMap(\.ref))
        for page in Set(gone.compactMap { store.dict(store.ref($0))["P"]?.ref }) {
            store.update(store.ref(page)) { dict in
                let kept = store.array(dict["B"]).filter { !gone.contains($0.ref ?? -1) }
                dict["B"] = kept.isEmpty ? nil : .array(kept)
            }
        }
        _set(all(store).filter { !nums.contains($0.ref ?? -1) }, in: store)
    }

    @MainActor
    static func list(_ document: MCPDocument, _ doc: Doc) -> JSON {
        let store = doc.store
        let threads = all(store).map { thread -> JSON in
            var out: [String: JSON] = ["obj": thread.ref.map { .integer($0) } ?? .null]
            if let info = store.dict(thread)["I"] { out["I"] = store.resolve(info).plain }
            out["beads"] = .array(_beads(thread, store).map { bead in
                let entries = store.dict(bead)
                return [
                    "obj": bead.ref.map { .integer($0) } ?? .null,
                    "page": entries["P"].flatMap(doc.index(of:)).map { .integer($0) } ?? .null,
                    "R": store.resolve(entries["R"]).plain
                ]
            })
            return .object(out)
        }
        return ["document": .string(document.name), "Threads": .array(threads)]
    }

    private static func _set(_ threads: [PDFValue], in store: PDFStore) {
        guard let root = store.root else { return }
        if let num = store.catalog["Threads"]?.ref, !threads.isEmpty { return store.set(num, .array(threads)) }
        store.update(root) { $0["Threads"] = threads.isEmpty ? nil : store.add(.array(threads)) }
    }

    private static func _beads(_ thread: PDFValue, _ store: PDFStore) -> [PDFValue] {
        guard let first = store.dict(thread)["F"] else { return [] }
        var out: [PDFValue] = []
        var bead: PDFValue? = first
        while let current = bead, out.count < 10000, !out.contains(where: { $0.ref == current.ref }) {
            out.append(current)
            bead = store.dict(current)["N"]
        }
        return out
    }
}
