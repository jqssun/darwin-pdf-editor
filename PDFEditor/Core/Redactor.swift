import CoreGraphics
import Foundation

enum RedactStyle: Int {
    case blackout = 1
    case erase = 2
}

enum Redactor {
    static func redact(_ doc: Doc, areas: [Page: [CGRect]], style: RedactStyle, text: Bool) -> Int {
        let pages = doc.pages
        var memo: [Int: Set<Int>] = [:]
        let refs = Dictionary(uniqueKeysWithValues: pages.map { ($0, _referenced($0, memo: &memo)) })
        let near = areas.keys.flatMap { page in [-1, 1].compactMap { step in page.index.flatMap { doc.page(at: $0 + step) } } }
        let involved = Set(areas.keys).union(near).union(pages.filter { page in
            areas.keys.contains { $0 != page && refs[$0]?.isDisjoint(with: refs[page] ?? []) == false }
        })
        var drawn = Dictionary(uniqueKeysWithValues: involved.map { ($0, _drawn($0)) })
        let streams = Dictionary(uniqueKeysWithValues: involved.map { ($0, _streams($0)) })
        var users: [Int: Int] = [:]
        for num in drawn.values.flatMap(\.self) {
            users[num, default: 0] += 1
        }
        let held = _held(doc, among: Set(areas.keys.flatMap { drawn[$0] ?? [] }), memo: &memo)
        let sharing = Dictionary(uniqueKeysWithValues: areas.keys.map { page in
            let own = streams[page] ?? [], used = drawn[page] ?? []
            return (
                page,
                involved.filter { $0 != page && !(own.isDisjoint(with: streams[$0] ?? []) && used.isDisjoint(with: drawn[$0] ?? [])) }
            )
        })
        var hit: Set<Page> = []
        var removed: Set<Int> = []
        var phrases: Set<String> = []
        func run(_ page: Page, _ rects: [CGRect], _ kind: RedactStyle, _ text: Bool) -> [CGRect]? {
            let exclusive = (drawn[page] ?? []).filter { users[$0] == 1 && !held.contains($0) }
            let (gone, fields) = _annotations(on: page, areas: rects)
            removed.formUnion(gone)
            guard let content = try? PageContent(page: page),
                  let done = try? _redact(content, areas: rects, style: kind, text: text, exclusive: exclusive, fields: fields)
            else { return gone.isEmpty && fields.isEmpty ? nil : [] }
            phrases.formUnion(done.phrases)
            let now = _drawn(page)
            for num in drawn[page] ?? [] {
                users[num, default: 1] -= 1
            }
            for num in now {
                users[num, default: 0] += 1
            }
            drawn[page] = now
            return done.regions
        }
        var spread: [Page: [CGRect]] = [:]
        for (page, rects) in areas.sorted(by: { ($0.key.index ?? 0) < ($1.key.index ?? 0) }) {
            guard let regions = run(page, rects, style, text) else { continue }
            hit.insert(page)
            let near = [-1, 1].compactMap { step in page.index.flatMap { doc.page(at: $0 + step) } }
            for other in Set((sharing[page] ?? []) + near) where other != page {
                let hidden = regions.filter { !$0.intersects(other.cropBox) }
                if !hidden.isEmpty { spread[other, default: []] += hidden }
            }
        }
        for (page, rects) in spread.sorted(by: { ($0.key.index ?? 0) < ($1.key.index ?? 0) }) {
            if run(page, rects, .erase, false) != nil { hit.insert(page) }
        }
        doc.prune(removed)
        if !hit.isEmpty {
            doc.store.rewrite = true
            _sanitize(doc, _Scrub(phrases))
        }
        return hit.count(where: { areas[$0] != nil })
    }

    static func apply(_ marks: [Annot]) throws -> Int {
        guard let doc = marks.first?.doc else { return 0 }
        let areas = marks.compactMap { mark in
            mark.page.map { (page: $0, style: mark.value("IC").array?.isEmpty == false ? RedactStyle.blackout : .erase, text: !mark.quads.isEmpty, rects: mark.quads.isEmpty ? [mark.rect] : mark.quads.map(\.bounds)) }
        }
        let overlays = marks.compactMap(RedactOverlay.init)
        for (page, left) in Dictionary(grouping: marks, by: \.page) {
            page?.delete(left)
        }
        var count = 0
        for style in [RedactStyle.blackout, .erase] {
            for text in [true, false] {
                let part = areas.filter { $0.style == style && $0.text == text }
                guard !part.isEmpty else { continue }
                count += redact(doc, areas: Dictionary(part.map { ($0.page, $0.rects) }, uniquingKeysWith: +), style: style, text: text)
            }
        }
        for (page, list) in Dictionary(grouping: overlays, by: \.page) {
            try RedactOverlay.draw(list, on: page)
        }
        return count
    }

    @discardableResult
    static func redact(_ content: PageContent, areas: [CGRect], style: RedactStyle, text: Bool = false) throws -> Bool {
        try _redact(content, areas: areas, style: style, text: text, exclusive: []) != nil
    }

    private static func _redact(
        _ content: PageContent,
        areas: [CGRect],
        style: RedactStyle,
        text: Bool,
        exclusive: Set<Int>,
        fields: [CGRect] = []
    ) throws -> (regions: [CGRect], phrases: [String])? {
        var builder = PageBuilder(content)
        builder.exclusive = exclusive
        builder.clean = true
        let hits = content.glyphs.filter { glyph in
            areas.contains { text ? $0.contains(CGPoint(x: glyph.bounds.midX, y: glyph.bounds.midY)) : _overlaps($0, glyph.bounds) }
        }
        builder.remove(hits)
        var boxes = runs(hits)
        var vector = false
        for paint in content.paints where areas.contains(where: { _overlaps($0, paint.bounds) }) {
            vector = true
            _remove(paint, areas: areas, content: content, builder: &builder)
        }
        let hidden = runs(hits.filter(\.invisible))
        let last = hits.filter { !$0.invisible }.map { _order($0.key.op) }.max()
        for image in content.images {
            let above = !text || last.map { _order(image.key) >= $0 } == true
            let open = above ? areas.filter { _overlaps($0, image.frame) } : []
            let under = text ? hidden.filter { _overlaps(CGRect(bounding: $0), image.frame) } : []
            guard !open.isEmpty || !under.isEmpty else { continue }
            if let burned = _burn(image, regions: open.map(\.corners) + under, style: style, builder: &builder) {
                builder.images[image.key] = burned
            } else {
                builder.dropped.insert(image.key)
            }
            boxes += open.map { $0.intersection(image.frame) }.filter { !$0.isNull && !$0.isEmpty }.map(\.corners)
        }
        guard !builder.isEmpty || style == .blackout && !fields.isEmpty else { return nil }
        if vector { boxes += areas.map(\.corners) }
        boxes += fields.map(\.corners)
        if style == .blackout { builder.appended = blackout(boxes) }
        try builder.build()
        builder.store.rewrite = true
        return (text ? boxes.map { CGRect(bounding: $0) } : areas, _groups(hits).map { $0.map(\.text).joined() })
    }

    static func blackout(_ boxes: [[CGPoint]]) -> Data {
        var out = "q\n0 g\n"
        for box in boxes {
            out += _path(box) + "\n"
        }
        out += "f\nQ\n"
        return Data(out.utf8)
    }

    static func runs(_ glyphs: [ContentGlyph]) -> [[CGPoint]] {
        _groups(glyphs).map { run in
            let turn = CGAffineTransform(rotationAngle: -run[0].angle)
            let box = CGRect(bounding: run.flatMap(\.quad).map { $0.applying(turn) })
            return box.corners.map { $0.applying(turn.inverted()) }
        }
    }

    private static func _groups(_ glyphs: [ContentGlyph]) -> [[ContentGlyph]] {
        var out: [[ContentGlyph]] = []
        for glyph in glyphs {
            if let last = out.last?.last, abs(last.flow - glyph.flow) <= 0.01, last.end.distance(to: glyph.origin) <= last.size * 0.6 {
                out[out.count - 1].append(glyph)
            } else {
                out.append([glyph])
            }
        }
        return out
    }

    private static func _overlaps(_ area: CGRect, _ bounds: CGRect) -> Bool {
        let common = area.intersection(bounds)
        return !common.isNull && (common.width > 0.01 || bounds.width < 0.01) && (common.height > 0.01 || bounds.height < 0.01)
    }

    private static func _order(_ key: OpKey) -> Int {
        key.usage.first ?? key.op
    }

    private static func _remove(_ paint: ContentPaint, areas: [CGRect], content: PageContent, builder: inout PageBuilder) {
        guard let first = paint.ops.first else { return }
        switch paint.kind {
        case .inlineImage:
            builder.dropped.insert(first)
        case _ where paint.clips:
            if let last = paint.ops.last { builder.replaced[last] = Data("n".utf8) }
        case .shading:
            _clip(paint, from: first, areas: areas.filter { _overlaps($0, paint.bounds) }, content: content, builder: &builder)
        case .path:
            let parts = paint.parts.isEmpty ? [(ops: Array(paint.ops.dropLast()), bounds: paint.bounds)] : paint.parts
            let covered = parts.filter { part in areas.contains { $0.contains(part.bounds) } }
            let kept = parts.filter { part in !areas.contains { $0.contains(part.bounds) } }
            guard let start = kept.first?.ops.first else { return builder.dropped.formUnion(paint.ops) }
            for part in covered {
                builder.dropped.formUnion(part.ops)
            }
            let open = areas.filter { area in kept.contains { _overlaps(area, $0.bounds) } }
            if !open.isEmpty { _clip(paint, from: start, areas: open, content: content, builder: &builder) }
        }
    }

    private static func _clip(_ paint: ContentPaint, from start: OpKey, areas: [CGRect], content: PageContent, builder: inout PageBuilder) {
        guard let last = paint.ops.last, !areas.isEmpty else { return }
        let back = paint.ctm.inverted()
        let outer = _path(content.mediaBox.insetBy(dx: -1, dy: -1).corners.map { $0.applying(back) })
        let clips = areas.map { outer + _path($0.corners.map { $0.applying(back) }) + "W* n\n" }.joined()
        builder.replaced[start] = Data("q \(clips)".utf8) + (builder.replaced[start] ?? content.bytes(start))
        builder.replaced[last] = (builder.replaced[last] ?? content.bytes(last)) + Data("\nQ".utf8)
    }

    private static func _path(_ points: [CGPoint]) -> String {
        let steps = points.enumerated().map { "\(PDFValue.format($1.x)) \(PDFValue.format($1.y)) \($0 == 0 ? "m" : "l")" }
        return steps.joined(separator: " ") + " h "
    }

    private static func _burn(_ image: ContentImage, regions: [[CGPoint]], style: RedactStyle, builder: inout PageBuilder) -> PDFValue? {
        let toUnit = image.ctm.inverted()
        return ImageCodec.burned(
            image.ref,
            regions: regions.map { $0.map { $0.applying(toUnit) } },
            light: image.isMask || style == .erase,
            into: &builder
        )
    }

    private static func _streams(_ page: Page) -> Set<Int> {
        let raw = page.dict["Contents"]
        return Set([raw?.ref].compactMap(\.self) + page.store.array(raw).compactMap(\.ref))
    }

    private static func _drawn(_ page: Page) -> Set<Int> {
        var out: Set<Int> = []
        if let data = try? PageContent.data(of: page.dict["Contents"], in: page.store) {
            _scan(data, resources: page.resources, store: page.store, into: &out, depth: 0)
        }
        return out
    }

    private static func _held(_ doc: Doc, among targets: Set<Int>, memo: inout [Int: Set<Int>]) -> Set<Int> {
        let store = doc.store
        var out: Set<Int> = []
        for annot in doc.pages.flatMap(\.annots) {
            for entry in store.dict(annot.dict["AP"]).values {
                let forms = if case .stream = store.resolve(entry) { [entry] } else { Array(store.dict(entry).values) }
                for form in forms {
                    var named: Set<Int> = form.ref.map { [$0] } ?? []
                    _xobjects(store.dict(store.resolve(form)["Resources"]), store: store, into: &named, memo: &memo, depth: 0)
                    guard !named.isDisjoint(with: targets) else { continue }
                    if let num = form.ref { out.insert(num) }
                    _form(form, resources: [:], store: store, into: &out, depth: 0)
                }
            }
        }
        return out
    }

    /// content streams and xobjects
    private static func _referenced(_ page: Page, memo: inout [Int: Set<Int>]) -> Set<Int> {
        var out = _streams(page)
        _xobjects(page.resources, store: page.store, into: &out, memo: &memo, depth: 0)
        return out
    }

    private static func _xobjects(
        _ resources: [String: PDFValue],
        store: PDFStore,
        into out: inout Set<Int>,
        memo: inout [Int: Set<Int>],
        depth: Int
    ) {
        guard depth < 8 else { return }
        for ref in store.dict(resources["XObject"]).values {
            guard let num = ref.ref, out.insert(num).inserted else { continue }
            if let known = memo[num] {
                out.formUnion(known)
                continue
            }
            var inner: Set<Int> = []
            let object = store.resolve(ref)
            if store.resolve(object["Subtype"]).name == "Form" {
                _xobjects(store.dict(object["Resources"]), store: store, into: &inner, memo: &memo, depth: depth + 1)
            }
            memo[num] = inner
            out.formUnion(inner)
        }
    }

    private static func _scan(_ data: Data, resources: [String: PDFValue], store: PDFStore, into out: inout Set<Int>, depth: Int) {
        guard depth < 8 else { return }
        let objects = store.dict(resources["XObject"])
        for name in _painted(data) {
            guard let ref = objects[name], let num = ref.ref, out.insert(num).inserted else { continue }
            _form(ref, resources: resources, store: store, into: &out, depth: depth + 1)
        }
    }

    private static func _painted(_ data: Data) -> Set<String> {
        let bytes = [UInt8](data)
        var out: Set<String> = []
        var last: String?
        var index = 0
        func word(at start: Int) -> Int {
            var end = start
            while end < bytes.count, PDFLexer.isRegular(bytes[end]) {
                end += 1
            }
            return end
        }
        while index < bytes.count {
            switch bytes[index] {
            case UInt8(ascii: "/"):
                let end = word(at: index + 1)
                last = String(decoding: bytes[index + 1 ..< end], as: UTF8.self)
                index = end
            case UInt8(ascii: "("):
                var depth = 0
                while index < bytes.count {
                    switch bytes[index] {
                    case UInt8(ascii: "\\"): index += 1
                    case UInt8(ascii: "("): depth += 1
                    case UInt8(ascii: ")"): depth -= 1
                    default: break
                    }
                    index += 1
                    if depth == 0 { break }
                }
            case UInt8(ascii: "%"):
                while index < bytes.count, bytes[index] != 0x0A, bytes[index] != 0x0D {
                    index += 1
                }
            case let byte where PDFLexer.isRegular(byte):
                let end = word(at: index)
                if end - index == 2, bytes[index] == UInt8(ascii: "D"), bytes[index + 1] == UInt8(ascii: "o"), let name = last {
                    out.insert(name)
                } else if end - index == 2, bytes[index] == UInt8(ascii: "I"), bytes[index + 1] == UInt8(ascii: "D") {
                    var stop = end + 1
                    while stop + 2 < bytes.count,
                          !(PDFLexer.isWhite(bytes[stop - 1]) && bytes[stop] == UInt8(ascii: "E") && bytes[stop + 1] == UInt8(ascii: "I")
                              && !PDFLexer.isRegular(bytes[stop + 2]))
                    {
                        stop += 1
                    }
                    index = stop + 2
                    continue
                }
                index = end
            default:
                index += 1
            }
        }
        return out
    }

    private static func _form(_ ref: PDFValue, resources: [String: PDFValue], store: PDFStore, into out: inout Set<Int>, depth: Int) {
        let form = store.resolve(ref)
        guard store.resolve(form["Subtype"]).name == "Form", let data = try? store.decoded(form) else { return }
        let own = store.dict(form["Resources"])
        _scan(data, resources: own.isEmpty ? resources : own, store: store, into: &out, depth: depth)
    }

    private static func _annotations(on page: Page, areas: [CGRect]) -> (gone: Set<Int>, fields: [CGRect]) {
        let doc = page.doc
        var doomed: [Annot] = []
        var fields: [CGRect] = []
        for annot in page.annots where annot.subtype != "Popup" && areas.contains(where: { _overlaps($0, annot.rect) }) {
            guard annot.subtype == "Widget" else {
                doomed.append(annot)
                continue
            }
            if areas.contains(where: { $0.insetBy(dx: -0.5, dy: -0.5).contains(annot.rect) }) {
                doomed.append(annot)
                fields.append(annot.rect)
            } else {
                _clear(doc.field(of: annot))
                fields += areas.map { $0.intersection(annot.rect) }.filter { !$0.isNull && !$0.isEmpty }
            }
        }
        return (page.delete(doomed), fields)
    }

    private static func _sanitize(_ doc: Doc, _ scrub: _Scrub) {
        guard !scrub.isEmpty else { return }
        let store = doc.store
        for (key, value) in store.dict(store.trailer["Info"]) {
            guard let text = store.resolve(value).text, let clean = scrub(text) else { continue }
            doc.setInfo(key, clean.isEmpty ? nil : .text(clean))
        }
        if let data = doc.metadata, let clean = _xml(data, scrub) { doc.setMetadata(clean) }
        let outlines = OutlineTree(store)
        for item in outlines.items.flatMap(\.flattened) {
            if let clean = scrub(item.title) { outlines.rename(item.id, to: clean) }
        }
        let files = doc.names("EmbeddedFiles").all
        let renamed = files.map { key, spec in
            (key: PDFValue.string(key).text.flatMap { scrub($0) }.map(Doc.key) ?? key, value: _spec(spec, scrub, store: store))
        }
        if !renamed.elementsEqual(files, by: { $0.key == $1.key && $0.value == $1.value }) {
            doc.updateCatalog("Names") { $0["EmbeddedFiles"] = store.add(PDFTree<Data>.node(renamed)) }
        }
        for annot in doc.pages.flatMap(\.annots) {
            if let text = annot.contents, let clean = scrub(text) { annot.contents = clean }
            if let rich = annot.richText, let clean = _xml(Data(rich.utf8), scrub) { annot.richText = String(decoding: clean, as: UTF8.self) }
            if let spec = annot.dict["FS"] {
                let clean = _spec(spec, scrub, store: store)
                if clean != spec { annot["FS"] = clean }
            }
        }
    }

    private static func _spec(_ spec: PDFValue, _ scrub: _Scrub, store: PDFStore) -> PDFValue {
        let old = store.dict(spec)
        var entries = old
        for key in ["F", "UF", "Desc"] {
            if let text = store.resolve(old[key]).text, let clean = scrub(text) { entries[key] = .text(clean) }
        }
        guard entries != old else { return spec }
        guard spec.ref != nil else { return .dict(entries) }
        store.update(spec) { $0 = entries }
        return spec
    }

    private static func _xml(_ data: Data, _ scrub: _Scrub) -> Data? {
        guard let xml = try? XMLDocument(data: data, options: .nodePreserveAll) else {
            return scrub(String(decoding: data, as: UTF8.self)).map { Data($0.utf8) }
        }
        var changed = false
        func walk(_ node: XMLNode) {
            for item in [node] + ((node as? XMLElement)?.attributes ?? []) where item.kind == .text || item.kind == .attribute {
                guard let text = item.stringValue, let clean = scrub(text) else { continue }
                item.stringValue = clean
                changed = true
            }
            node.children?.forEach(walk)
        }
        walk(xml)
        guard changed else { return nil }
        return XMP.data(xml)
    }

    private static func _clear(_ field: Field) {
        field.value = nil
        field.named.set("RV", nil)
        field.selected = []
        for widget in field.widgets {
            if widget.states.contains("Off") {
                widget.state = "Off"
            } else if field.type != "Btn" {
                widget["AP"] = nil
            }
        }
    }
}

private struct _Scrub {
    private let patterns: [NSRegularExpression]

    init(_ phrases: Set<String>) {
        patterns = phrases.sorted { $0.count > $1.count }.compactMap { phrase in
            let letters = phrase.filter { !$0.isWhitespace }
            guard letters.contains(where: { $0.isLetter || $0.isNumber }) else { return nil }
            let body = letters.map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: "\\s*")
            return try? NSRegularExpression(pattern: "(?<![\\p{L}\\p{N}])\(body)(?![\\p{L}\\p{N}])", options: .caseInsensitive)
        }
    }

    var isEmpty: Bool {
        patterns.isEmpty
    }

    func callAsFunction(_ text: String) -> String? {
        let clean = patterns.reduce(text) { $1.stringByReplacingMatches(in: $0, range: NSRange($0.startIndex..., in: $0), withTemplate: "") }
        return clean == text ? nil : clean
    }
}

extension Doc {
    func prune(_ removed: Set<Int>) {
        guard !removed.isEmpty else { return }
        let keys = Set(removed.compactMap { store.resolve(store.dict(store.ref($0))["StructParent"]).int })
        walk(skipping: removed) { num, value in
            if let scrubbed = _scrub(value, removed) { store.set(num, scrubbed) }
        }
        let root = store.catalog["StructTreeRoot"]
        guard !keys.isEmpty, let tree = store.dict(root)["ParentTree"] else { return }
        if tree.ref != nil {
            _trim(tree, keys: keys, depth: 0)
        } else if let trimmed = _trim(tree, keys: keys, depth: 0).value, let root {
            store.update(root) { $0["ParentTree"] = trimmed }
        }
    }

    private func _gone(_ value: PDFValue, _ removed: Set<Int>) -> Bool {
        if let num = value.ref, removed.contains(num) { return true }
        let info = store.dict(value)
        return store.resolve(info["Type"]).name == "OBJR" && info["Obj"]?.ref.map(removed.contains) == true
    }

    private func _scrub(_ value: PDFValue, _ removed: Set<Int>) -> PDFValue? {
        switch value {
        case let .array(items):
            var changed = false
            var out: [PDFValue] = []
            for item in items {
                if _gone(item, removed) {
                    changed = true
                } else if let next = _scrub(item, removed) {
                    out.append(next)
                    changed = true
                } else {
                    out.append(item)
                }
            }
            return changed ? .array(out) : nil
        case let .dict(entries):
            return _scrub(entries, removed).map(PDFValue.dict)
        case let .stream(entries, data):
            return _scrub(entries, removed).map { .stream($0, data) }
        default:
            return nil
        }
    }

    private func _scrub(_ entries: [String: PDFValue], _ removed: Set<Int>) -> [String: PDFValue]? {
        var out = entries
        var changed = false
        for (key, item) in entries where key != "Nums" && key != "Names" {
            if _gone(item, removed) {
                out[key] = nil
                if key == "IRT" { out["RT"] = nil }
                changed = true
            } else if let next = _scrub(item, removed) {
                out[key] = next
                changed = true
            }
        }
        return changed ? out : nil
    }

    @discardableResult
    private func _trim(_ node: PDFValue, keys: Set<Int>, depth: Int) -> (value: PDFValue?, range: ClosedRange<Int>?) {
        guard depth < 32 else { return (nil, nil) }
        var info = store.dict(node)
        var range: ClosedRange<Int>?
        let widen = { (key: ClosedRange<Int>) in range = range.map { min($0.lowerBound, key.lowerBound) ... max(
            $0.upperBound,
            key.upperBound
        ) } ?? key }
        let items = store.array(info["Nums"])
        var kept: [PDFValue] = []
        for pair in stride(from: 0, to: items.count - 1, by: 2) {
            guard let key = store.resolve(items[pair]).int, !keys.contains(key) else { continue }
            kept += [items[pair], items[pair + 1]]
            widen(key ... key)
        }
        for kid in store.array(info["Kids"]) {
            if let inner = _trim(kid, keys: keys, depth: depth + 1).range { widen(inner) }
        }
        if info["Nums"] != nil { info["Nums"] = .array(kept) }
        if info["Limits"] != nil { info["Limits"] = range.map { .array([.int($0.lowerBound), .int($0.upperBound)]) } }
        guard info != store.dict(node) else { return (nil, range) }
        if let num = node.ref { store.set(num, .dict(info)) }
        return (.dict(info), range)
    }
}
