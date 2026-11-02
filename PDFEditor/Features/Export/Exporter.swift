import AppKit
import PDFKit

enum Exporter {
    static let pageBreak = "\r\n\r\n"
    static let dpi: CGFloat = 300
    static let jpegQuality = 0.99

    static func write(_ data: Data, password: String = "", as format: ExportFormat, to url: URL) throws {
        guard let document = PDFDocument(data: data) else { throw CocoaError(.fileReadCorruptFile) }
        document.unlock(withPassword: password)
        try text(of: document, as: format).write(to: url, options: .atomic)
    }

    static func text(of document: PDFDocument, as format: ExportFormat) throws -> Data {
        let pages = (0 ..< document.pageCount).compactMap(document.page(at:))
        guard pages.contains(where: { $0.string?.contains { !$0.isWhitespace } == true }) else { throw ExportError.noText }
        guard let type = format.documentType else {
            return Data(pages.map { ($0.string ?? "") + pageBreak }.joined().utf8)
        }
        let text = NSMutableAttributedString()
        for page in pages {
            if let content = page.attributedString { text.append(content) }
            text.append(NSAttributedString(string: pageBreak))
        }
        return try text.data(
            from: NSRange(location: 0, length: text.length),
            documentAttributes: [.documentType: type, .characterEncoding: String.Encoding.utf8.rawValue]
        )
    }

    @MainActor
    static func image(of page: Page, with drawing: PageDrawing, as format: ExportFormat) throws -> Data {
        guard let data = drawing.image(page, scale: dpi / 72)?.data(as: format.type, quality: format == .jpg ? jpegQuality : nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return data
    }

    @MainActor
    static func writeImages(_ drawing: PageDrawing, as format: ExportFormat, to url: URL) async throws {
        let pages = drawing.doc.pages
        if pages.count == 1 {
            try image(of: pages[0], with: drawing, as: format).write(to: url, options: .atomic)
            return
        }
        let files = FileManager.default
        try? files.removeItem(at: url)
        try files.createDirectory(at: url, withIntermediateDirectories: true)
        for (index, page) in pages.enumerated() {
            let file = url.appendingPathComponent(String(localized: "page \(index + 1)")).appendingPathExtension(for: format.type)
            try autoreleasepool { try image(of: page, with: drawing, as: format).write(to: file) }
            await Task.yield()
        }
    }

    static func encrypted(_ data: Data, password: String, current: String = "") throws -> Data {
        try PDFStore(data: data, password: current).rewritten(.password(user: password, owner: password))
    }

    static func merged(_ sources: [(data: Data, password: String)]) throws -> Data {
        let store = PDFStore.blank()
        let out = Doc(store: store)
        var needs = false
        for source in sources {
            let doc = try Doc(data: source.data, password: source.password)
            let version = doc.store.reader?.version ?? "1.7"
            if store.version.map({ $0.compare(version, options: .numeric) == .orderedAscending }) ?? true { store.version = version }
            needs = needs || doc.store.lookup(doc.acroForm, "NeedAppearances") == .bool(true)
            _detach(doc)
            var map: [Int: Int] = [:]
            for (from, to) in [(doc.store.root, store.root), (doc.store.catalog["Pages"], store.catalog["Pages"])] {
                if let from = from?.ref, let to = to?.ref { map[from] = to }
            }
            let nums = doc.pages.map { page in
                let num = store.add(.null).ref ?? 0
                map[page.num] = num
                return num
            }
            for (page, num) in zip(doc.pages, nums) {
                var dict = page.portable
                for key in ["DPart", "StructParents", "B"] {
                    dict[key] = nil
                }
                store.set(num, store.copy(.dict(dict), from: doc.store, map: &map))
            }
            out.insert(nums.map(store.ref), at: out.pageCount)
            _merge(form: doc, into: out, map: &map)
            _merge(layers: doc, into: out, map: &map)
        }
        if out.acroForm != nil {
            let lacking = out.pages.flatMap(\.annots)
                .contains { $0.subtype == "Widget" && $0.isVisible && store.dict($0.dict["AP"])["N"] == nil }
            let fields = out.fields.contains { $0.type == "Sig" }
            out.updateForm { form in
                form["NeedAppearances"] = needs || lacking ? .bool(true) : nil
                form["SigFlags"] = fields ? .int(1) : nil
            }
        }
        return store.rewritten(.none)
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

    private static func _merge(form source: Doc, into out: Doc, map: inout [Int: Int]) {
        let form = source.store.dict(source.acroForm)
        let fields = source.store.array(form["Fields"])
        guard !fields.isEmpty else { return }
        let store = out.store
        var taken = Set(store.array(store.dict(out.acroForm)["Fields"]).compactMap { store.dict($0)["T"]?.text })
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
        out.updateForm { merged in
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

    private static func _merge(layers source: Doc, into out: Doc, map: inout [Int: Int]) {
        let from = source.store, store = out.store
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

    static func mergedName(_ first: String) -> String {
        String(localized: "\(first) (Merged).\("pdf")")
    }
}
