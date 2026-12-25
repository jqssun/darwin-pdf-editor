import CoreGraphics
import Foundation

final class Doc {
    let store: PDFStore
    var password: String
    private(set) var order: [Int] = []
    private var nodes: Set<Int> = []
    private var inherited: [Int: [String: PDFValue]] = [:]
    private var parents: [Int: Int] = [:]
    private var owners: (revision: Int, map: [Int: Int])?
    private var marked: (revision: Int, pages: [Int])?
    var labeled: PageLabels?

    init(store: PDFStore, password: String = "") {
        self.store = store
        self.password = password
        reload()
    }

    convenience init(data: Data, password: String = "") throws {
        try self.init(store: PDFStore(data: data, password: password), password: password)
    }

    static func firstPage<T>(of store: PDFStore, _ body: (Page) throws -> T) rethrows -> T? {
        let doc = Doc(store: store)
        return try withExtendedLifetime(doc) { try doc.page(at: 0).map(body) }
    }

    var preparers: [@Sendable (Doc) -> Void] = []
    var finishers: [@Sendable (Doc, Data) throws -> Data] = []

    var pageCount: Int {
        order.count
    }

    var pages: [Page] {
        order.map { Page(num: $0, doc: self) }
    }

    var bookmarks: IndexSet {
        get { _bookmarks(below: pageCount) }
        set {
            guard newValue != bookmarks, let data = AKBookmarks.write(newValue, into: metadata) else { return }
            setMetadata(data)
        }
    }

    var canBookmark: Bool {
        permissions.contains(.allowsDocumentAssembly)
    }

    private func _bookmarks(below count: Int) -> IndexSet {
        if marked?.revision != store.revision { marked = (store.revision, AKBookmarks.read(metadata)) }
        return IndexSet(marked?.pages.filter { (0 ..< count).contains($0) } ?? [])
    }

    func saved() throws -> Data {
        preparers.forEach { $0(self) }
        return try finishers.reduce(store.saved()) { try $1(self, $0) }
    }

    func rebase(_ data: Data) throws {
        try store.rebase(PDFFileReader(data: data, password: password))
        reload()
    }

    func addFont(_ name: String, base: String? = nil) {
        guard store.lookup(acroForm, "DR", "Font", name) == .null, let base = base ?? DefaultAppearance.standard[name],
              let font = FontResource.make(base, in: store) else { return }
        updateForm { form in
            var resources = store.dict(form["DR"])
            var fonts = store.dict(resources["Font"])
            fonts[name] = font
            resources["Font"] = .dict(fonts)
            form["DR"] = .dict(resources)
        }
    }

    var isSigned: Bool {
        fields.contains { $0.type == "Sig" && $0.value?.dict != nil }
    }

    func walk(skipping skipped: Set<Int> = [], _ visit: (Int, PDFValue) -> Void) {
        var seen: Set<Int> = []
        var queue = ["Root", "Info"].compactMap { store.trailer[$0]?.ref }
        while let num = queue.popLast() {
            guard !skipped.contains(num), seen.insert(num).inserted, let value = store.object(num) else { continue }
            value.refs(into: &queue)
            visit(num, value)
        }
    }

    func page(at index: Int) -> Page? {
        order.indices.contains(index) ? Page(num: order[index], doc: self) : nil
    }

    func index(of page: Page) -> Int? {
        page.doc === self ? order.firstIndex(of: page.num) : nil
    }

    func index(of ref: PDFValue) -> Int? {
        ref.ref.flatMap(order.firstIndex(of:))
    }

    func page(num: Int) -> Page? {
        inherited[num] != nil ? Page(num: num, doc: self) : nil
    }

    func reload() {
        var out: [Int] = []
        nodes = []
        inherited = [:]
        parents = [:]
        _walk(store.catalog["Pages"], parent: nil, carried: [:], depth: 0, into: &out)
        order = out
        owners = nil
        pages.forEach { $0.promote() }
    }

    func affectsTree(_ touched: Set<Int>) -> Bool {
        !nodes.isDisjoint(with: touched) || store.root?.ref.map(touched.contains) == true
    }

    func inherited(_ key: String, of page: Int) -> PDFValue? {
        inherited[page]?[key]
    }

    private func _walk(_ node: PDFValue?, parent: Int?, carried: [String: PDFValue], depth: Int, into out: inout [Int]) {
        guard depth < 256, let num = node?.ref, !nodes.contains(num), inherited[num] == nil else { return }
        let info = store.dict(node)
        if info["Type"]?.name == "Pages" || (info["Type"] == nil && info["Kids"] != nil) {
            nodes.insert(num)
            var carried = carried
            for key in Page.inheritable {
                if let value = info[key] { carried[key] = value }
            }
            for kid in store.array(info["Kids"]) {
                _walk(kid, parent: num, carried: carried, depth: depth + 1, into: &out)
            }
        } else if !info.isEmpty {
            inherited[num] = carried
            parents[num] = parent
            out.append(num)
        }
    }

    func insert(_ refs: [PDFValue], at index: Int) {
        let refs = refs.filter { $0.ref.map { inherited[$0] == nil } ?? false }
        guard !refs.isEmpty else { return }
        let anchor = page(at: index) ?? pages.last
        let parent = anchor.flatMap { parents[$0.num] } ?? store.catalog["Pages"]?.ref
        guard let parent else { return }
        for ref in refs {
            store.update(ref) { $0["Parent"] = store.ref(parent) }
        }
        store.update(store.ref(parent)) { node in
            var kids = node["Kids"].map { store.array($0) } ?? []
            let at = anchor.flatMap { page in kids.firstIndex { $0.ref == page.num } }.map { index < order.count ? $0 : $0 + 1 } ?? kids
                .count
            kids.insert(contentsOf: refs, at: at)
            node["Kids"] = .array(kids)
        }
        _count(from: parent, by: refs.count)
        let total = order.count
        reload()
        _shift(.insert(order.count - total, at: min(index, total)), total: total)
    }

    func insertBlank(at index: Int, media: CGRect? = nil) {
        let source = page(at: max(index - 1, 0))
        var dict: [String: PDFValue] = ["Type": .name("Page"), "MediaBox": .rect(media ?? source?.mediaBox ?? Page.letter), "Resources": .dict([:])]
        if media == nil, let source {
            if source.attribute("CropBox") != nil { dict["CropBox"] = .rect(source.cropBox) }
            if source.rotation != 0 { dict["Rotate"] = .int(source.rotation) }
        }
        insert([store.add(.dict(dict))], at: index)
    }

    func remove(_ gone: [Page]) {
        let groups = Dictionary(grouping: gone.filter { parents[$0.num] != nil }) { parents[$0.num] ?? 0 }
        guard !groups.isEmpty else { return }
        let total = order.count
        let indices = IndexSet(gone.compactMap(index(of:)))
        for (parent, pages) in groups {
            let nums = Set(pages.map(\.num))
            store.update(store.ref(parent)) { node in
                node["Kids"] = .array(store.array(node["Kids"]).filter { $0.ref.map { !nums.contains($0) } ?? true })
            }
            _count(from: parent, by: -nums.count)
        }
        reload()
        _shift(.remove(indices), total: total)
    }

    func move(_ page: Page, to index: Int) {
        guard let from = self.index(of: page) else { return }
        let kept = bookmarks.contains(from)
        materialize(page)
        remove([page])
        insert([page.ref], at: from < index ? index - 1 : index)
        if kept, let to = self.index(of: page) { bookmarks.insert(to) }
    }

    private func _shift(_ change: PageShift, total: Int) {
        shiftLabels(change, total: total)
        bookmarks = IndexSet(_bookmarks(below: total).compactMap(change.map))
    }

    func materialize(_ page: Page) {
        let own = page.dict
        let portable = page.portable
        let missing = Page.inheritable.filter { own[$0] == nil }
        guard !missing.isEmpty else { return }
        store.update(page.ref) { dict in
            for key in missing {
                dict[key] = portable[key] ?? (key == "CropBox" ? .rect(page.mediaBox) : key == "Rotate" ? .int(0) : nil)
            }
        }
    }

    private func _count(from node: Int, by delta: Int) {
        var current: Int? = node
        var guardrail = 0
        while let num = current, guardrail < 256 {
            store.update(store.ref(num)) { $0["Count"] = .int(($0["Count"]?.int ?? 0) + delta) }
            current = store.dict(store.ref(num))["Parent"]?.ref
            guardrail += 1
        }
    }

    func owner(of num: Int) -> Page? {
        if owners?.revision != store.revision {
            var map: [Int: Int] = [:]
            for page in pages {
                let list = page.dict["Annots"]
                if let ref = list?.ref { map[ref] = page.num }
                for ref in store.array(list).compactMap(\.ref) {
                    map[ref] = page.num
                }
            }
            owners = (store.revision, map)
        }
        return owners?.map[num].flatMap(page(num:))
    }

    func destination(_ value: PDFValue?) -> (page: Int, point: CGPoint?)? {
        var target = store.resolve(value)
        if target.name != nil || target.data != nil {
            target = named(target)
        }
        if let dict = target.dict, let inner = dict["D"] { target = store.resolve(inner) }
        guard let items = target.array, let first = items.first else { return nil }
        let index: Int? = if let num = first.ref { order.firstIndex(of: num) } else { first.int }
        guard let index, let page = page(at: index) else { return nil }
        let numbers = items.dropFirst(2).map { store.resolve($0).number }
        let point: CGPoint? = switch items.count > 1 ? store.resolve(items[1]).name : nil {
        case "XYZ": numbers.count >= 2 && (numbers[0] != nil || numbers[1] != nil)
            ? CGPoint(x: numbers[0] ?? 0, y: numbers[1] ?? page.cropBox.maxY) : nil
        case "FitH", "FitBH": numbers.first.flatMap(\.self).map { CGPoint(x: page.cropBox.minX, y: $0) }
        case "FitV", "FitBV": numbers.first.flatMap(\.self).map { CGPoint(x: $0, y: page.cropBox.maxY) }
        case "FitR": numbers.count >= 4 ? CGPoint(x: numbers[0] ?? 0, y: numbers[3] ?? 0) : nil
        default: nil
        }
        return (index, point)
    }

    func destination(page: Int, point: CGPoint?) -> PDFValue {
        let ref = store.ref(order[page])
        guard let point else { return .array([ref, .name("Fit")]) }
        return .array([ref, .name("XYZ"), .real(point.x), .real(point.y), .null])
    }

    func named(_ name: PDFValue) -> PDFValue {
        if let key = name.name, let found = store.dict(store.catalog["Dests"])[key] { return store.resolve(found) }
        guard let key = name.data ?? name.name?.data(using: .isoLatin1) else { return .null }
        return names("Dests").value(for: key).map(store.resolve) ?? .null
    }

    static func key(_ name: String) -> Data {
        PDFValue.text(name).data ?? Data()
    }
}

enum PageShift {
    case insert(Int, at: Int)
    case remove(IndexSet)

    func map(_ index: Int) -> Int? {
        switch self {
        case let .insert(count, at): index < at ? index : index + count
        case let .remove(gone): gone.contains(index) ? nil : index - gone.count(in: 0 ..< index)
        }
    }
}

protocol PDFTreeKey {
    static var leaf: String { get }
    static func precedes(_ lhs: Self, _ rhs: Self) -> Bool
    init?(treeKey: PDFValue)
    var treeKey: PDFValue { get }
}

extension Data: PDFTreeKey {
    static let leaf = "Names"

    static func precedes(_ lhs: Data, _ rhs: Data) -> Bool {
        lhs.lexicographicallyPrecedes(rhs)
    }

    init?(treeKey: PDFValue) {
        guard let data = treeKey.data else { return nil }
        self = data
    }

    var treeKey: PDFValue {
        .string(self)
    }
}

extension Int: PDFTreeKey {
    static let leaf = "Nums"

    static func precedes(_ lhs: Int, _ rhs: Int) -> Bool {
        lhs < rhs
    }

    init?(treeKey: PDFValue) {
        guard let int = treeKey.int else { return nil }
        self = int
    }

    var treeKey: PDFValue {
        .int(self)
    }
}

struct PDFTree<Key: PDFTreeKey> {
    let store: PDFStore
    let root: PDFValue

    func value(for key: Key) -> PDFValue? {
        _find(key, in: root, depth: 0)
    }

    var all: [(key: Key, value: PDFValue)] {
        var out: [(key: Key, value: PDFValue)] = []
        _collect(root, into: &out, depth: 0)
        return out
    }

    static func node(_ entries: [(key: Key, value: PDFValue)]) -> PDFValue {
        .dict([Key.leaf: .array(entries.sorted { Key.precedes($0.key, $1.key) }.flatMap { [$0.key.treeKey, $0.value] })])
    }

    private func _find(_ wanted: Key, in node: PDFValue, depth: Int) -> PDFValue? {
        let info = store.dict(node)
        guard depth < 64 else { return nil }
        let entries = store.array(info[Key.leaf])
        for pair in stride(from: 0, to: entries.count - 1, by: 2) {
            if let found = Key(treeKey: store.resolve(entries[pair])), !Key.precedes(found, wanted),
               !Key.precedes(wanted, found) { return entries[pair + 1] }
        }
        for kid in store.array(info["Kids"]) {
            let limits = store.array(store.dict(kid)["Limits"]).compactMap { Key(treeKey: store.resolve($0)) }
            if limits.count == 2, Key.precedes(wanted, limits[0]) || Key.precedes(limits[1], wanted) { continue }
            if let found = _find(wanted, in: kid, depth: depth + 1) { return found }
        }
        return nil
    }

    private func _collect(_ node: PDFValue, into out: inout [(key: Key, value: PDFValue)], depth: Int) {
        guard depth < 64 else { return }
        let info = store.dict(node)
        let entries = store.array(info[Key.leaf])
        for pair in stride(from: 0, to: entries.count - 1, by: 2) {
            if let found = Key(treeKey: store.resolve(entries[pair])) { out.append((found, entries[pair + 1])) }
        }
        for kid in store.array(info["Kids"]) {
            _collect(kid, into: &out, depth: depth + 1)
        }
    }
}

extension Doc {
    func names(_ tree: String) -> PDFTree<Data> {
        PDFTree(store: store, root: store.lookup(store.root, "Names", tree))
    }

    @discardableResult
    func setName(_ name: String, in tree: String, to value: PDFValue?) -> PDFValue? {
        let key = Doc.key(name), all = names(tree).all
        let entries = all.filter { $0.key != key } + (value.map { [(key, $0)] } ?? [])
        let node = PDFTree<Data>.node(entries)
        if let num = store.dict(store.catalog["Names"])[tree]?.ref, !entries.isEmpty {
            store.set(num, node)
        } else {
            let ref = entries.isEmpty ? nil : store.add(node)
            updateCatalog("Names") { $0[tree] = ref }
        }
        return all.first { $0.key == key }?.value
    }

    func updateCatalog(_ key: String, _ change: (inout [String: PDFValue]) -> Void) {
        guard let root = store.root else { return }
        let holder = store.catalog[key]
        if let holder, holder.ref != nil, store.resolve(holder).dict != nil { return store.update(holder, change) }
        var entries = store.dict(holder)
        change(&entries)
        store.update(root) { $0[key] = entries.isEmpty ? nil : .dict(entries) }
    }

    func embed(_ data: Data, named name: String, mime: String? = nil, modified: Date? = nil) -> PDFValue {
        var params: [String: PDFValue] = ["Size": .int(data.count)]
        if let modified { params["ModDate"] = PDFDate.value(modified) }
        var info: [String: PDFValue] = ["Type": .name("EmbeddedFile"), "Params": .dict(params)]
        if let mime { info["Subtype"] = .name(mime) }
        let file = store.add(.flate(data, info))
        return .dict(["Type": .name("Filespec"), "F": .text(name), "UF": .text(name), "EF": .dict(["F": file, "UF": file])])
    }
}
