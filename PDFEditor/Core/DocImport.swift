import Foundation

extension Doc {
    func adopt(_ source: Doc, at index: Int) {
        let from = source.store
        let needs = from.lookup(source.acroForm, "NeedAppearances") == .bool(true)
        let signing = source.fields.contains { $0.type == "Sig" }
        Self._detach(source)
        var map = _seed(from)
        let start = min(index, pageCount), count = pageCount
        insert(_copy(source.pages, from: from, map: &map), at: start)
        _merge(form: source, map: &map)
        _merge(layers: source, map: &map)
        guard acroForm != nil else { return }
        let lacking = pages[start ..< start + pageCount - count].flatMap(\.annots)
            .contains { $0.subtype == "Widget" && $0.isVisible && store.dict($0.dict["AP"])["N"] == nil }
        guard needs || lacking || signing else { return }
        updateForm { form in
            if needs || lacking { form["NeedAppearances"] = .bool(true) }
            if signing, form["SigFlags"] == nil { form["SigFlags"] = .int(1) }
        }
    }

    static func extracted(_ pages: [Page], crop: CGRect? = nil) -> Data {
        let out = Doc(store: .blank())
        guard let source = pages.first?.doc else { return out.store.rewritten(.none) }
        out.store.version = source.store.version ?? source.store.reader.flatMap { $0.version.isEmpty ? nil : $0.version }
        var map = out._seed(source.store)
        out.insert(out._copy(pages, from: source.store, map: &map, stop: _foreign(pages, in: source)), at: 0)
        if let crop { out.pages.forEach { $0.setBox("CropBox", to: crop) } }
        return out.store.rewritten(.none)
    }

    private func _seed(_ source: PDFStore) -> [Int: Int] {
        var map: [Int: Int] = [:]
        for (from, to) in [(source.root, store.root), (source.catalog["Pages"], store.catalog["Pages"])] {
            if let from = from?.ref, let to = to?.ref { map[from] = to }
        }
        return map
    }

    private func _copy(_ pages: [Page], from source: PDFStore, map: inout [Int: Int], stop: Set<Int> = []) -> [PDFValue] {
        let nums = pages.map { page in
            let num = store.add(.null).ref ?? 0
            map[page.num] = num
            return num
        }
        for (page, num) in zip(pages, nums) {
            var dict = page.portable
            for key in ["DPart", "StructParents", "B"] {
                dict[key] = nil
            }
            store.set(num, store.copy(.dict(dict), from: source, map: &map, stop: stop))
        }
        return nums.map(store.ref)
    }

    private static func _foreign(_ pages: [Page], in source: Doc) -> Set<Int> {
        let store = source.store
        let kept = Set(pages.map(\.num))
        let own = Set(pages.flatMap(\.annots).map(\.num))
        var stop: Set<Int> = []
        for page in source.pages where !kept.contains(page.num) {
            stop.insert(page.num)
            stop.formUnion(page.annots.map(\.num).filter { !own.contains($0) })
        }
        var fields: Set<Int> = []
        var queue = store.array(store.dict(source.acroForm)["Fields"]).compactMap(\.ref)
        while let num = queue.popLast(), fields.insert(num).inserted {
            queue += store.array(store.dict(store.ref(num))["Kids"]).compactMap(\.ref)
        }
        var used: Set<Int> = []
        for num in own {
            var current: Int? = num
            while let next = current, used.insert(next).inserted {
                current = store.dict(store.ref(next))["Parent"]?.ref
            }
        }
        return stop.union(fields.subtracting(used))
    }

    private static func _detach(_ doc: Doc) {
        let store = doc.store
        for page in doc.pages {
            for annot in page.annots {
                if let dest = annot.dict["Dest"], let explicit = _explicit(dest, in: doc) { annot["Dest"] = explicit }
                if let action = _action(annot.dict["A"], in: doc, depth: 0) { annot["A"] = action }
                if let actions = _action(annot.dict["AA"], in: doc, depth: 0) { annot["AA"] = actions }
            }
            if let actions = _action(page.dict["AA"], in: doc, depth: 0) { store.update(page.ref) { $0["AA"] = actions } }
        }
        for field in doc.fields where field.type == "Sig" && field.value != nil {
            field.value = nil
        }
        let form = store.dict(doc.acroForm)
        for root in store.array(form["Fields"]) {
            store.update(root) { field in
                for key in ["DA", "Q"] where field[key] == nil {
                    field[key] = form[key]
                }
            }
        }
    }

    private static func _action(_ value: PDFValue?, in doc: Doc, depth: Int) -> PDFValue? {
        guard let value, depth < 16 else { return nil }
        let store = doc.store
        if let num = value.ref {
            if let fixed = _action(store.object(num), in: doc, depth: depth + 1) { store.set(num, fixed) }
            return nil
        }
        if let items = value.array {
            let fixed = items.map { _action($0, in: doc, depth: depth + 1) }
            return fixed.contains { $0 != nil } ? .array(zip(items, fixed).map { $1 ?? $0 }) : nil
        }
        guard case var .dict(info) = value else { return nil }
        var changed = false
        if store.resolve(info["S"]).name == "GoTo", let target = info["D"].flatMap({ _explicit($0, in: doc) }) {
            info["D"] = target
            changed = true
        }
        for (key, item) in info where key == "Next" || info["S"] == nil {
            if let fixed = _action(item, in: doc, depth: depth + 1) {
                info[key] = fixed
                changed = true
            }
        }
        return changed ? .dict(info) : nil
    }

    private static func _explicit(_ value: PDFValue, in doc: Doc) -> PDFValue? {
        let store = doc.store
        var target = store.resolve(value)
        guard target.name != nil || target.data != nil else { return nil }
        target = doc.named(target)
        if let inner = target.dict?["D"] { target = store.resolve(inner) }
        return target.array.map(PDFValue.array)
    }

    private func _merge(form source: Doc, map: inout [Int: Int]) {
        let form = source.store.dict(source.acroForm)
        let fields = source.store.array(form["Fields"])
        guard !fields.isEmpty else { return }
        var taken = Set(store.array(store.dict(acroForm)["Fields"]).compactMap { store.dict($0)["T"]?.text })
        let copied = fields.map { store.copy($0, from: source.store, map: &map) }
        for ref in copied {
            guard let name = store.dict(ref)["T"]?.text else { continue }
            var unique = name
            var count = 2
            while taken.contains(unique) {
                unique = "\(name)-\(count)"
                count += 1
            }
            if unique != name { store.update(ref) { $0["T"] = .text(unique) } }
            taken.insert(unique)
        }
        let order = source.store.array(form["CO"]).map { store.copy($0, from: source.store, map: &map) }
        let resources = store.dict(store.copy(form["DR"] ?? .dict([:]), from: source.store, map: &map))
        updateForm { merged in
            merged["Fields"] = .array(store.array(merged["Fields"]) + copied)
            if !order.isEmpty { merged["CO"] = .array(store.array(merged["CO"]) + order) }
            var own = store.dict(merged["DR"])
            for (kind, entries) in resources {
                if let items = store.resolve(entries).array {
                    let kept = store.array(own[kind])
                    own[kind] = .array(kept + items.filter { !kept.contains($0) })
                } else if store.resolve(entries).dict != nil {
                    own[kind] = .dict(store.dict(own[kind]).merging(store.dict(entries)) { kept, _ in kept })
                }
            }
            if !own.isEmpty { merged["DR"] = .dict(own) }
            for key in ["DA", "Q"] where merged[key] == nil {
                merged[key] = form[key]
            }
        }
    }

    private func _merge(layers source: Doc, map: inout [Int: Int]) {
        let from = source.store
        let properties = from.dict(from.catalog["OCProperties"])
        guard !properties.isEmpty, let root = store.root else { return }
        let config = from.dict(properties["D"])
        var copied: [String: [PDFValue]] = [:]
        for (key, value) in [("OCGs", properties["OCGs"])] + ["ON", "OFF", "Order", "RBGroups", "Locked"].map({ ($0, config[$0]) }) {
            copied[key] = value.map { store.array(store.copy($0, from: from, map: &map)) } ?? []
        }
        store.update(root) { catalog in
            var merged = store.dict(catalog["OCProperties"])
            var defaults = store.dict(merged["D"])
            for key in ["OCGs", "ON", "OFF", "Order", "RBGroups", "Locked"] {
                let holder = key == "OCGs" ? merged : defaults
                var items = store.array(holder[key])
                let unique = ["OCGs", "ON", "OFF", "Locked"].contains(key)
                items += (copied[key] ?? []).filter { !unique || !items.contains($0) }
                if key == "OCGs" {
                    merged[key] = .array(items)
                } else {
                    defaults[key] = items.isEmpty ? nil : .array(items)
                }
            }
            merged["D"] = .dict(defaults)
            catalog["OCProperties"] = .dict(merged)
        }
    }
}
