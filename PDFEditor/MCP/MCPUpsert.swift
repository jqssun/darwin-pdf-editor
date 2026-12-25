import Foundation

struct MCPUpsert<Object>: Sendable {
    let name: String
    let about: String
    let noun: String
    let added: String
    let changed: String
    let keys: [MCPKey]
    var extra: [String: JSON] = [:]
    var required: [String] = []
    let find: @MainActor @Sendable (MCPDocument, Int, MCPInput) throws -> Object
    var named: (@MainActor @Sendable (MCPDocument, String) throws -> Int)?
    let create: @MainActor @Sendable (MCPInput, Page, DocumentEditor) throws -> Object?
    let set: @MainActor @Sendable ([MCPKey], MCPInput, Object) throws -> Void
    let describe: @MainActor @Sendable (MCPDocument, Object) -> [JSON]

    @MainActor
    func make(_ input: MCPInput, in document: MCPDocument, editor: DocumentEditor) throws -> (made: [Object], skipped: [Int]) {
        guard input.has("page") || input.has("pages") else { throw MCPError("pass page or pages to add, or obj to change") }
        let pages = try input.has("pages") ? document.pages(input).compactMap(editor.doc.page(at:)) : [document.page(input).page]
        var made: [Object] = [], skipped: [Int] = []
        for page in pages {
            guard let object = try create(input, page, editor) else {
                skipped += page.index.map { [$0] } ?? []
                continue
            }
            try set(keys.filter { !required.contains($0.name) }, input, object)
            made.append(object)
        }
        guard !made.isEmpty else {
            throw MCPError("text not found on page \(skipped.map(String.init).joined(separator: ", "))")
        }
        return (made, skipped)
    }
}

extension MCPTool {
    static func upsert<Object>(_ spec: MCPUpsert<Object>) -> MCPTool {
        let properties = spec.keys.properties.merging(spec.extra) { $1 }.merging([
            "page": MCPSchema.integer("0-based, adds a new one"),
            "pages": MCPSchema.array(["type": "integer"], "adds one to each"),
            "obj": MCPSchema.objects("\(spec.noun) to change" + (spec.named == nil ? "" : ", by number or full name"), named: spec.named != nil)
        ]) { $1 }
        return MCPTool(
            name: spec.name,
            description: spec.about,
            input: MCPSchema.object(properties)
        ) { document, input in
            if let nums = try document.objects(input, named: spec.named.map { named in { try named(document, $0) } }) {
                let found = try nums.map { try spec.find(document, $0, input) }
                try document.perform(spec.changed) { _ in
                    for object in found { try spec.set(spec.keys, input, object) }
                }
                return .json(_results(found.flatMap { spec.describe(document, $0) }))
            }
            var done: (made: [Object], skipped: [Int]) = ([], [])
            try document.perform(spec.added) { done = try spec.make(input, in: document, editor: $0) }
            let results = done.made.flatMap { spec.describe(document, $0) }
            guard input.has("pages") else { return .json(_results(results)) }
            return .json(["results": .array(results), "skipped": .array(done.skipped.map { .integer($0) })])
        }
    }

    private static func _results(_ results: [JSON]) -> JSON {
        results.count == 1 ? results[0] : .array(results)
    }
}
