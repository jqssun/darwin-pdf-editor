import Foundation

extension MCPDocument {
    static let hidden: Set = ["P", "Parent", "AAPL:AKExtras"]

    func page(_ input: MCPInput) throws -> (index: Int, page: Page) {
        let doc = try editor().doc
        let index = try doc.checked(input.required("page", "a 0-based page index", \.int))
        return (index, Page(num: doc.order[index], doc: doc))
    }

    func pages(_ input: MCPInput) throws -> [Int] {
        let doc = try editor().doc
        guard let pages = try input.value("pages", "an array of 0-based page indices", \.ints) else {
            return input.has("page") ? try [page(input).index] : Array(0 ..< doc.pageCount)
        }
        guard !pages.isEmpty else { throw MCPError("pages is empty") }
        return try pages.map { try doc.checked($0) }
    }

    func objects(_ input: MCPInput, named: ((String) throws -> Int)? = nil) throws -> [Int]? {
        var seen: Set<Int> = []
        return try input.value("obj", named == nil ? "an object number or an array of them" : "an object number, a full field name or an array of them") { $0.array ?? [$0] }?
            .map { target in
                if let num = target.int { return num }
                guard let name = target.string, let named else { throw MCPError("obj takes object numbers\(named == nil ? "" : " or full field names")") }
                return try named(name)
            }
            .filter { seen.insert($0).inserted }
    }

    func annot(_ num: Int, subtype: String? = nil) throws -> Annot {
        let doc = try editor().doc
        let annot = Annot(num: num, doc: doc)
        guard doc.store.object(num) != nil, annot.page != nil else { throw MCPError("object \(num) is not an annotation on a page") }
        if let subtype, annot.subtype != subtype { throw MCPError("object \(num) is \(annot.subtype), not \(subtype)") }
        return annot
    }

    func describe(_ annot: Annot) -> JSON {
        var entries = annot.dict.filter { !$0.key.hasPrefix(PrivateKey.prefix + "_") }
        for key in Self.hidden { entries[key] = nil }
        var out: [String: JSON] = [
            "document": .string(name),
            "obj": .integer(annot.num),
            "page": annot.page.flatMap { annot.doc.index(of: $0) }.map { .integer($0) } ?? .null
        ]
        if let dest = entries["Dest"] { out["Dest"] = MCPDest.plain(dest, in: annot.doc) }
        if ToolKind(annot)?.markup != nil || annot.subtype == "Link", let text = model.editor?.markedText(annot) { out["text"] = .string(text) }
        return PDFValue.dict(entries).plain.merging(out)
    }
}

extension Doc {
    func checked(_ index: Int, _ key: String = "page", through last: Int? = nil) throws -> Int {
        let last = last ?? pageCount - 1
        guard (0 ... last).contains(index) else { throw MCPError("\(key) \(index) is out of range (0-\(last))") }
        return index
    }
}
