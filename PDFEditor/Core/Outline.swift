import Foundation

struct Outline: Identifiable {
    struct Flags: OptionSet {
        let rawValue: Int

        static let italic = Self(rawValue: 1)
        static let bold = Self(rawValue: 2)
    }

    let id: Int
    let title: String
    let target: PDFValue?
    let color: RGBA?
    let flags: Flags
    let open: Bool
    let children: [Outline]

    static func items(in doc: Doc) -> [Outline] {
        OutlineTree(doc.store).items
    }

    var flattened: [Outline] {
        [self] + children.flatMap(\.flattened)
    }

    func page(in doc: Doc) -> Int? {
        doc.destination(target)?.page
    }
}

struct OutlineTree {
    static let top = 0

    let store: PDFStore
    private var kids: [Int: [Int]] = [:]
    private var parents: [Int: Int] = [:]
    private var changed: Set<Int> = []
    private var parented: Set<Int> = []

    init(_ store: PDFStore) {
        self.store = store
        var seen = Set([Self.top] + [store.catalog["Outlines"]?.ref].compactMap(\.self))
        var stack = [Self.top]
        while let node = stack.popLast() {
            var list: [Int] = []
            var next = _entries(node)["First"]
            while let num = next?.ref, let item = store.object(num)?.dict, seen.insert(num).inserted {
                list.append(num)
                parents[num] = node
                next = item["Next"]
            }
            kids[node] = list
            stack += list.reversed()
        }
        parented = Set(kids.filter { !$0.value.isEmpty }.keys)
    }

    var items: [Outline] {
        _items(of: Self.top, depth: 0)
    }

    func kids(of node: Int) -> [Int] {
        kids[node] ?? []
    }

    func parent(of num: Int) -> Int? {
        parents[num]
    }

    func depth(of num: Int) -> Int {
        _chain(num).count - 1
    }

    func roots(_ picked: Set<Int>) -> [Int] {
        var out: [Int] = []
        var stack = Array(kids(of: Self.top).reversed())
        while let num = stack.popLast() {
            if picked.contains(num) {
                out.append(num)
            } else {
                stack += kids(of: num).reversed()
            }
        }
        return out
    }

    func canShift(_ picked: Set<Int>, down: Bool) -> Bool {
        roots(picked).contains { num in
            let list = parents[num].map(kids(of:)) ?? []
            return list.firstIndex(of: num).map { down ? $0 < list.count - 1 : $0 > 0 } ?? false
        }
    }

    func canOutdent(_ picked: Set<Int>) -> Bool {
        roots(picked).contains { parents[$0] != Self.top }
    }

    @discardableResult
    mutating func add(_ title: String, target: [String: PDFValue?], into parent: Int, after sibling: Int?) -> Int? {
        guard parent == Self.top || parents[parent] != nil,
              let num = store.add(.dict(target.compactMapValues { $0 }.merging(["Title": .text(title)]) { $1 })).ref else { return nil }
        _attach([num], into: parent, after: sibling)
        return num
    }

    func canMove(_ picked: [Int], into parent: Int, after sibling: Int?) -> Bool {
        let blocked = Set(roots(Set(picked)))
        return !blocked.isEmpty && (parent == Self.top || parents[parent] != nil)
            && !([parent] + _chain(parent)).contains(where: blocked.contains) && sibling.map(blocked.contains) != true
    }

    mutating func move(_ picked: [Int], into parent: Int, after sibling: Int?) {
        guard canMove(picked, into: parent, after: sibling) else { return }
        let moving = roots(Set(picked))
        moving.forEach { _detach($0) }
        _attach(moving, into: parent, after: sibling)
    }

    mutating func remove(_ picked: [Int]) {
        for num in roots(Set(picked)) {
            _detach(num)
            var stack = [num]
            while let gone = stack.popLast() {
                stack += kids.removeValue(forKey: gone) ?? []
                parents[gone] = nil
            }
        }
    }

    mutating func shift(_ picked: [Int], down: Bool) {
        let moving = roots(Set(picked))
        for num in down ? moving.reversed() : moving {
            guard let parent = parents[num], var list = kids[parent], let at = list.firstIndex(of: num) else { continue }
            let to = down ? at + 1 : at - 1
            guard list.indices.contains(to), !moving.contains(list[to]) else { continue }
            list.swapAt(at, to)
            _set(parent, list)
        }
    }

    mutating func indent(_ picked: [Int]) {
        for num in roots(Set(picked)) {
            guard let parent = parents[num], let at = kids(of: parent).firstIndex(of: num), at > 0 else { continue }
            let into = kids(of: parent)[at - 1]
            move([num], into: into, after: kids(of: into).last)
        }
    }

    mutating func outdent(_ picked: [Int]) {
        for num in roots(Set(picked)).reversed() {
            guard let parent = parents[num], let grand = parents[parent] else { continue }
            move([num], into: grand, after: parent)
        }
    }

    func rename(_ num: Int, to title: String) {
        _known([num]).forEach { _put($0, ["Title": .text(title)]) }
    }

    func point(_ picked: [Int], to target: [String: PDFValue?]) {
        _known(picked).forEach { _put($0, target) }
    }

    static func dest(_ target: PDFValue) -> [String: PDFValue?] {
        ["Dest": target, "A": nil]
    }

    func color(_ picked: [Int], _ color: RGBA?) {
        let value = color.flatMap { $0.near(.black) ? nil : $0.pdf }
        _known(picked).forEach { _put($0, ["C": value]) }
    }

    func flag(_ picked: [Int], _ flag: Outline.Flags, on: Bool) {
        for num in _known(picked) {
            var flags = Outline.Flags(rawValue: store.resolve(_entries(num)["F"]).int ?? 0).intersection([.italic, .bold])
            if on { flags.insert(flag) } else { flags.remove(flag) }
            _put(num, ["F": flags.isEmpty ? nil : .int(flags.rawValue)])
        }
    }

    func save() {
        let live = changed.filter { $0 == Self.top || parents[$0] != nil }
        guard !live.isEmpty, _root() != nil else { return }
        live.forEach(_link)
        let counted = Set(live.flatMap { [$0] + _chain($0) })
        counted.sorted { depth(of: $0) > depth(of: $1) }.forEach(_recount)
    }

    private func _items(of node: Int, depth: Int) -> [Outline] {
        guard depth < 64 else { return [] }
        return kids(of: node).map { num in
            let item = _entries(num)
            let action = store.dict(item["A"])
            return Outline(
                id: num,
                title: store.resolve(item["Title"]).text ?? "",
                target: item["Dest"] ?? (store.resolve(action["S"]).name == "GoTo" ? action["D"] : nil),
                color: RGBA(pdf: store.resolve(item["C"]).numbers ?? []),
                flags: Outline.Flags(rawValue: store.resolve(item["F"]).int ?? 0),
                open: _count(num) > 0,
                children: _items(of: num, depth: depth + 1)
            )
        }
    }

    private func _known(_ picked: [Int]) -> [Int] {
        picked.filter { parents[$0] != nil }
    }

    private func _entries(_ node: Int) -> [String: PDFValue] {
        node == Self.top ? store.dict(store.catalog["Outlines"]) : store.object(node)?.dict ?? [:]
    }

    private func _ref(_ node: Int) -> PDFValue {
        node == Self.top ? store.catalog["Outlines"] ?? .null : store.ref(node)
    }

    private func _chain(_ num: Int) -> [Int] {
        var out: [Int] = []
        var current = parents[num]
        while let node = current, out.count <= parents.count {
            out.append(node)
            current = parents[node]
        }
        return out
    }

    private func _count(_ num: Int) -> Int {
        kids(of: num).isEmpty ? 0 : store.resolve(_entries(num)["Count"]).int ?? 0
    }

    private mutating func _set(_ node: Int, _ list: [Int]) {
        kids[node] = list
        changed.insert(node)
    }

    private mutating func _detach(_ num: Int) {
        guard let parent = parents.removeValue(forKey: num) else { return }
        _set(parent, kids(of: parent).filter { $0 != num })
    }

    private mutating func _attach(_ nums: [Int], into parent: Int, after sibling: Int?) {
        var list = kids(of: parent)
        let at = sibling.map { list.firstIndex(of: $0).map { $0 + 1 } ?? list.count } ?? 0
        list.insert(contentsOf: nums, at: at)
        nums.forEach { parents[$0] = parent }
        _set(parent, list)
    }

    private func _root() -> PDFValue? {
        if let ref = store.catalog["Outlines"], ref.ref != nil, store.resolve(ref).dict != nil { return ref }
        guard let catalog = store.root else { return nil }
        var entries = store.dict(store.catalog["Outlines"])
        entries["Type"] = .name("Outlines")
        let ref = store.add(.dict(entries))
        store.update(catalog) { $0["Outlines"] = ref }
        return ref
    }

    private func _link(_ node: Int) {
        let list = kids(of: node)
        _put(node, ["First": list.first.map(store.ref), "Last": list.last.map(store.ref)])
        for (index, num) in list.enumerated() {
            _put(num, [
                "Parent": _ref(node),
                "Prev": index > 0 ? store.ref(list[index - 1]) : nil,
                "Next": index < list.count - 1 ? store.ref(list[index + 1]) : nil
            ])
        }
    }

    private func _recount(_ node: Int) {
        let list = kids(of: node)
        let shown = list.reduce(0) { $0 + 1 + max(_count($1), 0) }
        guard node != Self.top else { return _put(node, ["Count": shown > 0 ? .int(shown) : nil]) }
        let open = !parented.contains(node) || _count(node) > 0
        _put(node, ["Count": list.isEmpty ? nil : .int(open ? shown : -shown)])
    }

    private func _put(_ node: Int, _ values: [String: PDFValue?]) {
        let entries = _entries(node)
        guard values.contains(where: { entries[$0.key] != $0.value }) else { return }
        store.update(_ref(node)) { dict in
            for (key, value) in values {
                dict[key] = value
            }
        }
    }
}
