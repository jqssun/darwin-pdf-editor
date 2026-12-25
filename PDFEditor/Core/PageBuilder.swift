import Foundation

struct PageBuilder {
    private struct _Rewrite {
        var body = Data()
        var added: [String: [String: PDFValue]] = [:]
        var used: [String: Set<String>] = [:]
        var sanitized: Set<String> = []
        var bare = false
    }

    private static let neutral: Set = ["q", "Q", "BMC", "BDC", "EMC", "MP", "DP", "BX", "EX"]

    let content: PageContent
    var removed: Set<GlyphKey> = []
    var dropped: Set<OpKey> = []
    var replaced: [OpKey: Data] = [:]
    var wrapped: [OpKey: (before: Data, after: Data)] = [:]
    var stripped: Set<OpKey> = []
    var images: [OpKey: PDFValue] = [:]
    var placed: [OpKey: [(object: PDFValue, ctm: CGAffineTransform)]] = [:]
    var appended = Data()
    var exclusive: Set<Int> = []
    var clean = false
    var frame: (ctm: CGAffineTransform, clip: CGRect)?
    private var names: [String: [String: PDFValue]] = [:]

    init(_ content: PageContent) {
        self.content = content
    }

    var store: PDFStore {
        guard let store = content.store as? PDFStore else { preconditionFailure("page content without editable store") }
        return store
    }

    var isEmpty: Bool {
        removed.isEmpty && dropped.isEmpty && replaced.isEmpty && wrapped.isEmpty && images.isEmpty && placed.isEmpty && appended.isEmpty
    }

    func add(_ value: PDFValue) -> PDFValue {
        store.add(value)
    }

    func copy(_ value: PDFValue, from source: PDFObjects) -> PDFValue {
        source === content.store ? value : store.copy(value, from: source)
    }

    mutating func xobject(_ value: PDFValue, prefix: String) -> String {
        resource(value.ref == nil ? store.add(value) : value, kind: "XObject", prefix: prefix)
    }

    mutating func resource(_ value: PDFValue, kind: String, prefix: String) -> String {
        let taken = Set(content.store.dict(_top[kind]).keys).union((names[kind] ?? [:]).keys)
        let name = Self._unique(prefix, taken: taken)
        names[kind, default: [:]][name] = value
        return name
    }

    mutating func place(_ object: PDFValue, ctm: CGAffineTransform, at key: OpKey) -> Bool {
        let source = content.store
        let info = source.resolve(object)
        let box = (source.resolve(info["BBox"]).rect ?? CGRect(x: 0, y: 0, width: 1, height: 1))
            .applying(source.resolve(info["Matrix"]).matrix ?? .identity)
        let shown = box.applying(ctm).intersection(content.cropBox)
        guard let spot = content.spots[key], Self._invertible(spot.state.ctm),
              shown.isNull || spot.state.clip.insetBy(dx: -1, dy: -1).contains(shown) else { return false }
        placed[key, default: []].append((object, ctm))
        return true
    }

    mutating func remove(_ glyphs: [ContentGlyph]) {
        for glyph in glyphs {
            removed.insert(glyph.key)
            stripped.formUnion(glyph.marks)
        }
    }

    mutating func build() throws {
        guard let num = content.num else { throw PDFFileReader.Unsupported() }
        let draws = exclusive.isEmpty ? [:] : _draws()
        let result = try _rewrite([], draws: draws)
        var resources = _top
        _merge(result, into: &resources, extra: names)
        let head = frame.map { "q\n\($0.ctm.operands) cm\n\(Self._rect($0.clip)) re W n\n" } ?? (result.bare ? "q\n" : nil)
        var stream = head.map { Data($0.utf8) + result.body + Data("\nQ\n".utf8) } ?? result.body
        if stream.last.map(PDFLexer.isWhite) == false { stream.append(0x0A) }
        stream.append(appended)
        let contents = store.add(.flate(stream))
        let clean = clean
        store.update(store.ref(num)) { page in
            page["Contents"] = contents
            page["Resources"] = .dict(resources)
            Self._stamp(&page, clean: clean)
        }
    }

    private var _top: [String: PDFValue] {
        content.store.dict(content.page["Resources"])
    }

    private static func _stamp(_ dict: inout [String: PDFValue], clean: Bool) {
        if clean {
            for key in ["Thumb", "PieceInfo", "LastModified"] {
                dict[key] = nil
            }
        } else if dict["PieceInfo"] != nil {
            dict["LastModified"] = PDFDate.value(Date())
        }
    }

    private static func _rect(_ rect: CGRect) -> String {
        [rect.minX, rect.minY, rect.width, rect.height].map { PDFValue.format($0) }.joined(separator: " ")
    }

    private static func _unique(_ prefix: String, taken: Set<String>) -> String {
        var index = 1
        while taken.contains("\(prefix)\(index)") {
            index += 1
        }
        return "\(prefix)\(index)"
    }

    private func _fresh(_ prefix: String, kind: String, usage: [Int], resources: [String: PDFValue], in result: _Rewrite) -> String {
        var taken = Set(content.store.dict(resources[kind]).keys).union((result.added[kind] ?? [:]).keys)
        if usage.isEmpty { taken.formUnion((names[kind] ?? [:]).keys) }
        return Self._unique(prefix, taken: taken)
    }

    private func _merge(_ result: _Rewrite, into resources: inout [String: PDFValue], extra: [String: [String: PDFValue]]) {
        let source = content.store
        var objects = source.dict(resources["XObject"]).filter { result.used["XObject"]?.contains($0.key) == true }
        objects.merge(result.added["XObject"] ?? [:]) { $1 }
        objects.merge(extra["XObject"] ?? [:]) { $1 }
        resources["XObject"] = objects.isEmpty ? nil : .dict(objects)
        var properties = source.dict(resources["Properties"]).filter {
            !result.sanitized.contains($0.key) || result.used["Properties"]?.contains($0.key) == true
        }
        properties.merge(result.added["Properties"] ?? [:]) { $1 }
        properties.merge(extra["Properties"] ?? [:]) { $1 }
        if resources["Properties"] != nil || !properties.isEmpty { resources["Properties"] = properties.isEmpty ? nil : .dict(properties) }
    }

    private func _draws() -> [Int: Int] {
        var out: [Int: Int] = [:]
        for stream in content.streams.values {
            let objects = content.store.dict(stream.resources["XObject"])
            for op in stream.ops where op.name == "Do" {
                if let num = op.operands.first?.name.flatMap({ objects[$0]?.ref }) { out[num, default: 0] += 1 }
            }
        }
        return out
    }

    private func _settle(_ made: PDFValue, replacing original: PDFValue?, draws: [Int: Int]) -> PDFValue {
        guard let num = original?.ref, exclusive.contains(num), draws[num] == 1,
              let value = made.ref.flatMap(store.object) else { return made }
        store.set(num, value)
        return store.ref(num)
    }

    private mutating func _rewrite(_ usage: [Int], draws: [Int: Int]) throws -> _Rewrite {
        guard let stream = content.streams[usage] else { return _Rewrite() }
        let bytes = stream.data
        var keys = Set(removed.map(\.op)).union(dropped).union(stripped)
        keys.formUnion(replaced.keys)
        keys.formUnion(wrapped.keys)
        keys.formUnion(images.keys)
        keys.formUnion(placed.keys)
        let touched = Set(keys.map(\.usage))
        let glyphs = Dictionary(grouping: content.glyphs.filter { $0.key.op.usage == usage }, by: \.key.op)
        let objects = content.store.dict(stream.resources["XObject"])
        var out = _Rewrite()
        out.used["XObject"] = _type3(stream.resources)
        let plan = _plan(usage, stream: stream, into: &out)
        var cursor = bytes.startIndex
        var depth = 0
        for (index, op) in stream.ops.enumerated() {
            let key = OpKey(usage: usage, op: index)
            var replacement: Data?
            if dropped.contains(key) {
                replacement = Data()
            } else if let data = replaced[key] {
                replacement = data
            } else if ["Tj", "TJ", "'", "\""].contains(op.name), let shown = glyphs[key],
                      shown.contains(where: { removed.contains($0.key) })
            {
                replacement = _show(op, glyphs: shown)
            } else if stripped.contains(key), op.name == "BDC" {
                replacement = _marked(op, usage: usage, resources: stream.resources, into: &out)
            } else if op.name == "Do", let name = op.operands.first?.name {
                if let image = images[key] {
                    let fresh = _fresh("Im", kind: "XObject", usage: usage, resources: stream.resources, in: out)
                    out.added["XObject", default: [:]][fresh] = _settle(image, replacing: objects[name], draws: draws)
                    replacement = Data("/\(fresh) Do".utf8)
                } else if touched.contains(where: { $0.count > usage.count && Array($0.prefix(usage.count + 1)) == usage + [index] }) {
                    let fresh = _fresh("Fm", kind: "XObject", usage: usage, resources: stream.resources, in: out)
                    out.added["XObject", default: [:]][fresh] = try _form(
                        name,
                        usage: usage + [index],
                        resources: stream.resources,
                        draws: draws
                    )
                    replacement = Data("/\(fresh) Do".utf8)
                } else {
                    out.used["XObject", default: []].insert(name)
                    _borrowed(usage + [index], form: objects[name], into: &out.used)
                }
            } else if op.name == "Q", depth == 0 {
                replacement = Data()
            } else if ["BDC", "DP"].contains(op.name), let name = op.operands.last?.name {
                out.used["Properties", default: []].insert(name)
            }
            let kept = replacement ?? Data(bytes[bytes.startIndex + op.range.lowerBound ..< bytes.startIndex + op.range.upperBound])
            if !kept.isEmpty {
                if op.name == "q" { depth += 1 }
                if op.name == "Q" { depth -= 1 }
                if depth == 0, !Self.neutral.contains(op.name) { out.bare = true }
            }
            out.body.append(bytes[cursor ..< bytes.startIndex + op.range.lowerBound])
            let around = plan[index]
            out.body.append((wrapped[key]?.before ?? Data()) + (around?.before ?? Data()) + kept + (around?.after ?? Data()) + (wrapped[key]?.after ?? Data()))
            cursor = bytes.startIndex + op.range.upperBound
        }
        out.body.append(bytes[cursor...])
        out.body.append(contentsOf: Array(String(repeating: "\nQ", count: max(0, depth)).utf8))
        return out
    }

    private func _plan(_ usage: [Int], stream: PageContent.Stream, into out: inout _Rewrite) -> [Int: (before: Data, after: Data)] {
        var plan: [Int: (before: Data, after: Data)] = [:]
        func add(_ index: Int, before: Data, after: Data = Data()) {
            plan[index, default: (Data(), Data())].before.append(before)
            plan[index, default: (Data(), Data())].after.append(after)
        }
        var lifted = Set<Int>()
        for (key, items) in placed.filter({ $0.key.usage == usage }).sorted(by: { $0.key.op < $1.key.op }) {
            guard let spot = content.spots[key] else { continue }
            let drawing = items.reduce(into: Data()) { $0.append(_drawing($1, spot: spot, resources: stream.resources, usage: usage, into: &out)) }
            guard spot.text, let start = stream.ops[..<key.op].lastIndex(where: { $0.name == "BT" }) else {
                add(key.op, before: drawing)
                continue
            }
            let marks = Self._open(stream.ops, from: start, to: key.op)
            let splits = [key.op] + marks + marks.compactMap { Self._close($0, in: stream.ops) }
            let restores = splits.compactMap { content.spots[OpKey(usage: usage, op: $0)].flatMap(Self._restore) }
            guard splits.count == marks.count * 2 + 1, restores.count == splits.count, !_clips(usage, stream.ops, from: start) else {
                add(start, before: drawing)
                continue
            }
            add(key.op, before: Data("\nET".utf8) + drawing + Data("BT\n".utf8) + restores[0])
            for (index, restore) in zip(splits, restores).dropFirst() where lifted.insert(index).inserted {
                add(index, before: Data("\nET\n".utf8), after: Data("\nBT\n".utf8) + restore)
            }
        }
        return plan
    }

    private func _drawing(
        _ item: (object: PDFValue, ctm: CGAffineTransform),
        spot: PageContent.Spot,
        resources: [String: PDFValue],
        usage: [Int],
        into out: inout _Rewrite
    ) -> Data {
        let source = content.store
        let name = source.dict(resources["XObject"]).first { $0.value == item.object }?.key ?? {
            let prefix = source.resolve(item.object)["Subtype"]?.name == "Form" ? "Fm" : "Im"
            let fresh = _fresh(prefix, kind: "XObject", usage: usage, resources: resources, in: out)
            out.added["XObject", default: [:]][fresh] = item.object
            return fresh
        }()
        out.used["XObject", default: []].insert(name)
        let state = spot.state
        let resets = [(state.charSpacing, 0, "Tc"), (state.wordSpacing, 0, "Tw"), (state.scale * 100, 100, "Tz"),
                      (state.leading, 0, "TL"), (Double(state.render), 0, "Tr"), (state.rise, 0, "Ts")]
            .filter { $0.0 != $0.1 }
            .map { "\(PDFValue.format($0.1)) \($0.2)\n" }
            .joined()
        return Data("\nq\n\(resets)\(item.ctm.concatenating(state.ctm.inverted()).operands) cm\n/\(name) Do\nQ\n".utf8)
    }

    private func _clips(_ usage: [Int], _ ops: [ContentOp], from start: Int) -> Bool {
        for index in start + 1 ..< ops.count {
            if ops[index].name == "ET" { return false }
            if let spot = content.spots[OpKey(usage: usage, op: index)], spot.state.render >= 4 { return true }
        }
        return false
    }

    private static func _open(_ ops: [ContentOp], from start: Int, to end: Int) -> [Int] {
        var open: [Int] = []
        for index in start + 1 ..< end {
            switch ops[index].name {
            case "BDC", "BMC": open.append(index)
            case "EMC": _ = open.popLast()
            default: break
            }
        }
        return open
    }

    private static func _close(_ mark: Int, in ops: [ContentOp]) -> Int? {
        var depth = 0
        for index in mark + 1 ..< ops.count {
            switch ops[index].name {
            case "BDC", "BMC": depth += 1
            case "EMC" where depth == 0: return index
            case "EMC": depth -= 1
            default: break
            }
        }
        return nil
    }

    private static func _restore(_ spot: PageContent.Spot) -> Data? {
        guard spot.text, _invertible(spot.tlm) else { return nil }
        let shift = spot.tm.concatenating(spot.tlm.inverted())
        let vertical = spot.state.font?.vertical == true
        let (along, across) = vertical ? (shift.ty, shift.tx) : (shift.tx, shift.ty)
        let unit = spot.state.size * (vertical ? 1 : spot.state.scale)
        let moved = abs(along) > 1e-4
        guard abs(across) <= 1e-4, !moved || unit != 0 else { return nil }
        let line = spot.tlm == .identity ? "" : "\(spot.tlm.operands) Tm\n"
        return Data((line + (moved ? "[\(PDFValue.format(-along * 1000 / unit))] TJ\n" : "")).utf8)
    }

    private static func _invertible(_ matrix: CGAffineTransform) -> Bool {
        abs(matrix.a * matrix.d - matrix.b * matrix.c) > 1e-12
    }

    private func _borrowed(_ usage: [Int], form: PDFValue?, into used: inout [String: Set<String>]) {
        let store = content.store
        let info = store.resolve(form)
        guard store.resolve(info["Subtype"]).name == "Form", store.dict(info["Resources"]).isEmpty, usage.count < 16 else { return }
        let ops = content.streams[usage]?.ops ?? (try? ContentStream.ops(store.decoded(info))) ?? []
        for (index, op) in ops.enumerated() {
            if op.name == "Do", let name = op.operands.first?.name {
                used["XObject", default: []].insert(name)
                _borrowed(usage + [index], form: _parentObjects(usage)[name], into: &used)
            } else if ["BDC", "DP"].contains(op.name), let name = op.operands.last?.name {
                used["Properties", default: []].insert(name)
            }
        }
    }

    private func _parentObjects(_ usage: [Int]) -> [String: PDFValue] {
        var current = usage
        while !current.isEmpty, content.streams[current] == nil {
            current.removeLast()
        }
        return content.store.dict(content.streams[current]?.resources["XObject"])
    }

    private func _type3(_ resources: [String: PDFValue]) -> Set<String> {
        let store = content.store
        var out: Set<String> = []
        for font in store.dict(resources["Font"]).values {
            let info = store.dict(font)
            guard store.resolve(info["Subtype"]).name == "Type3", store.dict(info["Resources"]).isEmpty else { continue }
            for proc in store.dict(info["CharProcs"]).values {
                for op in (try? ContentStream.ops(store.decoded(proc))) ?? [] where op.name == "Do" {
                    if let name = op.operands.first?.name { out.insert(name) }
                }
            }
        }
        return out
    }

    private mutating func _form(_ name: String, usage: [Int], resources: [String: PDFValue], draws: [Int: Int]) throws -> PDFValue {
        let source = content.store
        let ref = source.dict(resources["XObject"])[name]
        guard case let .stream(dict, _) = source.resolve(ref) else { throw PDFFileReader.Unsupported() }
        let result = try _rewrite(usage, draws: draws)
        var copy = dict.filter { !["Length", "Filter", "DecodeParms", "DL", "Resources"].contains($0.key) }
        var own = content.streams[usage]?.resources ?? [:]
        _merge(result, into: &own, extra: [:])
        copy["Resources"] = .dict(own)
        Self._stamp(&copy, clean: clean)
        return _settle(store.add(.flate(result.body, copy)), replacing: ref, draws: draws)
    }

    private func _show(_ op: ContentOp, glyphs: [ContentGlyph]) -> Data {
        let elements = op.name == "TJ" ? (op.operands.first?.array ?? []) : [op.operands.last ?? .string(Data())]
        var items: [PDFValue] = []
        func push(_ number: Double) {
            if case let .real(last)? = items.last {
                items[items.count - 1] = .real(last + number)
            } else {
                items.append(.real(number))
            }
        }
        for (index, element) in elements.enumerated() {
            guard let data = element.data else {
                if let number = element.number { push(number) }
                continue
            }
            var kept = Data()
            for glyph in glyphs.filter({ $0.key.element == index }).sorted(by: { $0.key.offset < $1.key.offset }) {
                if removed.contains(glyph.key) {
                    if !kept.isEmpty { items.append(.string(kept)) }
                    kept = Data()
                    push(glyph.adjust)
                } else {
                    kept.append(data[data.startIndex + glyph.key.offset ..< data.startIndex + glyph.key.offset + glyph.length])
                }
            }
            if !kept.isEmpty { items.append(.string(kept)) }
        }
        var out = Data()
        let numbers = op.operands.compactMap(\.number)
        if op.name == "\"", numbers.count >= 2 {
            out.append(contentsOf: Array("\(PDFValue.format(numbers[0])) Tw \(PDFValue.format(numbers[1])) Tc ".utf8))
        }
        if op.name != "Tj", op.name != "TJ" { out.append(contentsOf: Array("T* ".utf8)) }
        PDFValue.array(items).write(to: &out)
        out.append(contentsOf: Array(" TJ".utf8))
        return out
    }

    private func _marked(_ op: ContentOp, usage: [Int], resources: [String: PDFValue], into out: inout _Rewrite) -> Data? {
        guard let tag = op.operands.first?.name, let last = op.operands.last else { return nil }
        let source = content.store
        let hidden: Set = ["ActualText", "Alt", "E"]
        var bytes = PDFValue.name(tag).serialized
        bytes.append(0x20)
        if let inline = last.dict {
            PDFValue.dict(inline.filter { !hidden.contains($0.key) }).write(to: &bytes)
        } else if let name = last.name {
            let properties = source.dict(source.dict(resources["Properties"])[name]).filter { !hidden.contains($0.key) }
            let fresh = _fresh("MC", kind: "Properties", usage: usage, resources: resources, in: out)
            out.added["Properties", default: [:]][fresh] = store.add(.dict(properties))
            out.sanitized.insert(name)
            PDFValue.name(fresh).write(to: &bytes)
        } else {
            return nil
        }
        bytes.append(contentsOf: Array(" BDC".utf8))
        return bytes
    }
}
