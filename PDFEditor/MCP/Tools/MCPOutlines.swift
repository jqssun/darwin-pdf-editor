import Foundation

extension MCPTool {
    static let outlines = MCPTool(
        name: "Outlines",
        description: """
        The document outline, children after their parent. op insert adds an item with a Title and usually a Dest, A or URI. Use \
        children to add several. Parent and Prev set the position, for op move as well. To change an item, pass its obj without \
        op. op delete includes the children.
        """,
        input: MCPSchema.object([
            "op": MCPSchema.string(oneOf: ["insert", "delete", "move"]),
            "obj": MCPSchema.objects(""),
            "Parent": MCPSchema.integer("top level by default, also for op move"),
            "Prev": ["type": ["integer", "null"], "description": "item before it under the same Parent, null = first, default last"],
            "Title": MCPSchema.string(),
            "C": MCPOutlines.color.schema,
            "F": MCPSchema.integer("1 italic, 2 bold, 3 both"),
            "children": MCPSchema.array(["type": "object"], "several items to insert, instead of a single Title: [{\"Title\": \"A\", \"Dest\": 0, \"children\": [{\"Title\": \"B\", \"Dest\": 0}]}]"),
            "cursor": MCPSchema.cursor
        ].merging(MCPDest.keys) { $1 })
    ) { document, input in
        let editor = try document.editor()
        let op = try input.string("op")
        let nums = try document.objects(input)
        guard op != nil || nums != nil else {
            try input.plain("op or obj")
            return try .json(MCPOutlines.list(document, editor.doc, from: input.cursor()))
        }
        try input.refuseCursor()
        guard editor.doc.canBookmark else {
            throw MCPError("the permissions of \(document.name) do not allow changing its outline")
        }
        let tree = OutlineTree(editor.store)
        if let bad = nums?.first(where: { tree.parent(of: $0) == nil }) { throw MCPError("object \(bad) is not an outline item") }
        let style = try MCPOutlines.style(input)
        let targeted = MCPDest.targets.contains { input.values[$0] != nil }
        switch op {
        case nil:
            let nums = nums ?? []
            let title = try input.string("Title")
            guard title != nil || targeted || !style.isEmpty else { throw MCPError("pass Title, Dest, A, URI, C or F") }
            let name = title != nil && !targeted && style.isEmpty ? String(localized: "Rename") : String(localized: "Edit Outline")
            try MCPOutlines.edit(document, name, [input]) { tree, targets in
                if let title { nums.forEach { tree.rename($0, to: title) } }
                if let target = targets[0] { tree.point(nums, to: target) }
                style.forEach { $0(&tree, nums) }
            }
            return .json(MCPOutlines.changed(document, editor.doc, nums))
        case "insert":
            let entries = try MCPOutlines.entries(input)
            let (parent, after) = try MCPOutlines.place(input, tree: tree)
            var added: [Int] = []
            try MCPOutlines.edit(document, String(localized: "Add Item"), entries.map(\.input)) { tree, targets in
                var last: [Int: Int] = [:]
                for (entry, target) in zip(entries, targets) {
                    let under = entry.parent.map { added[$0] } ?? parent
                    guard let num = tree.add(entry.title, target: target ?? [:], into: under, after: last[under] ?? (under == parent ? after : nil)) else {
                        throw MCPError("\(entry.title) could not be added")
                    }
                    entry.style.forEach { $0(&tree, [num]) }
                    added.append(num)
                    last[under] = num
                }
            }
            return .json(MCPOutlines.changed(document, editor.doc, added))
        case "delete":
            guard let nums else { throw MCPError("obj is missing") }
            try MCPOutlines.edit(document, String(localized: "Delete")) { tree, _ in tree.remove(nums) }
            return .json(["document": .string(document.name), "deleted": .array(nums.map(JSON.integer))])
        case "move":
            guard let nums else { throw MCPError("obj is missing") }
            let (parent, after) = try MCPOutlines.place(input, tree: tree, moving: nums)
            guard tree.canMove(nums, into: parent, after: after) else { throw MCPError("cannot move an item into or after itself") }
            try MCPOutlines.edit(document, String(localized: "Move")) { tree, _ in tree.move(nums, into: parent, after: after) }
            return .json(MCPOutlines.changed(document, editor.doc, nums))
        case let op?:
            throw MCPError("unknown op \(op)")
        }
    }
}

@MainActor
enum MCPOutlines {
    typealias Style = (inout OutlineTree, [Int]) -> Void

    struct Entry {
        let input: MCPInput
        let title: String
        let style: [Style]
        let parent: Int?
    }

    nonisolated static let color = MCPKey("C", .color, "text color, null = black")

    static func list(_ document: MCPDocument, _ doc: Doc, from start: Int) -> JSON {
        let tree = OutlineTree(doc.store)
        return JSON.object(["document": .string(document.name)]).merging(MCPList.entries("Outlines", tree.items.flatMap(\.flattened), from: start) { _item($0, in: tree, doc) })
    }

    static func changed(_ document: MCPDocument, _ doc: Doc, _ nums: [Int]) -> JSON {
        let tree = OutlineTree(doc.store), nums = Set(nums)
        return ["document": .string(document.name), "Outlines": .array(tree.items.flatMap(\.flattened).filter { nums.contains($0.id) }.map { _item($0, in: tree, doc) })]
    }

    static func edit(_ document: MCPDocument, _ name: String, _ inputs: [MCPInput] = [], _ change: (inout OutlineTree, [[String: PDFValue?]?]) throws -> Void) throws {
        try document.perform(name) { editor in
            let targets = try inputs.map { try MCPDest.target($0, in: editor.doc) }
            try editor.editOutline(name) { try change(&$0, targets) }
        }
    }

    static func entries(_ input: MCPInput) throws -> [Entry] {
        guard let children = input.values["children"] else { return [try _entry(input, under: nil)] }
        if let mixed = ["Title", "C", "F"].first(where: input.has) ?? MCPDest.targets.first(where: input.has) {
            throw MCPError("\(mixed) belongs inside children")
        }
        var out: [Entry] = []
        try _flatten(children, under: nil, into: &out)
        return out
    }

    private static let _itemKeys = Set(["Title", "C", "F", "children"] + MCPDest.targets)

    private static func _flatten(_ children: JSON, under parent: Int?, into out: inout [Entry]) throws {
        guard let list = children.array, !list.isEmpty else { throw MCPError("children must be an array of items with a Title") }
        for item in list {
            guard let values = item.object else { throw MCPError("children must be an array of items with a Title") }
            if let bad = values.keys.sorted().first(where: { !_itemKeys.contains($0) }) {
                throw MCPError("unknown key \(bad) in children (\(_itemKeys.sorted().joined(separator: ", ")))")
            }
            out.append(try _entry(MCPInput(values: values), under: parent))
            if let kids = values["children"] { try _flatten(kids, under: out.count - 1, into: &out) }
        }
    }

    private static func _entry(_ input: MCPInput, under parent: Int?) throws -> Entry {
        Entry(input: input, title: try input.required("Title", "a string", \.string), style: try style(input), parent: parent)
    }

    static func style(_ input: MCPInput) throws -> [Style] {
        var out: [Style] = []
        if input.values["C"] != nil {
            let rgb = try input.color("C")
            out.append { $0.color($1, rgb) }
        }
        if let flags = try input.int("F") {
            guard (0 ... 3).contains(flags) else { throw MCPError("F must be 0-3") }
            out.append { tree, nums in
                tree.flag(nums, .italic, on: flags & 1 != 0)
                tree.flag(nums, .bold, on: flags & 2 != 0)
            }
        }
        return out
    }

    static func place(_ input: MCPInput, tree: OutlineTree, moving: [Int] = []) throws -> (parent: Int, after: Int?) {
        let parent = try input.int("Parent") ?? OutlineTree.top
        guard parent == OutlineTree.top || tree.parent(of: parent) != nil else { throw MCPError("Parent \(parent) is not an outline item") }
        let siblings = tree.kids(of: parent)
        guard let raw = input.values["Prev"] else { return (parent, siblings.last { !moving.contains($0) }) }
        guard !raw.isNull else { return (parent, nil) }
        guard let prev = raw.int else { throw MCPError("Prev must be an object number or null") }
        guard siblings.contains(prev) else { throw MCPError("Prev \(prev) is not \(parent == OutlineTree.top ? "at the top level" : "under Parent \(parent)") (items there: \(siblings))") }
        return (parent, prev)
    }

    private static func _item(_ item: Outline, in tree: OutlineTree, _ doc: Doc) -> JSON {
        let entries = doc.store.dict(doc.store.ref(item.id))
        var out: [String: JSON] = [
            "obj": .integer(item.id),
            "Title": .string(item.title),
            "page": item.page(in: doc).map { .integer($0) } ?? .null,
            "open": .bool(item.open)
        ]
        if let dest = entries["Dest"] { out["Dest"] = MCPDest.plain(dest, in: doc) }
        if let action = entries["A"] { out["A"] = doc.store.resolve(action).plain }
        if let rgb = doc.store.resolve(entries["C"]).numbers { out["C"] = .array(rgb.map(JSON.number)) }
        if !item.flags.isEmpty { out["F"] = .integer(item.flags.rawValue) }
        if let parent = tree.parent(of: item.id), parent != OutlineTree.top { out["Parent"] = .integer(parent) }
        return .object(out)
    }
}
