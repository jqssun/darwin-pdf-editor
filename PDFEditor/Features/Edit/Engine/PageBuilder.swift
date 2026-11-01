import Foundation

struct PageBuilder {
    let content: PageContent
    var removed: Set<GlyphKey> = []
    var dropped: Set<OpKey> = []
    var replaced: [OpKey: Data] = [:]
    var stripped: Set<OpKey> = []
    var images: [OpKey: PDFValue] = [:]
    var appended = Data()
    private(set) var writer = PDFFileWriter()
    private var xobjects: [String: PDFValue] = [:]

    init(_ content: PageContent) {
        self.content = content
    }

    var isEmpty: Bool {
        removed.isEmpty && dropped.isEmpty && replaced.isEmpty && images.isEmpty && appended.isEmpty
    }

    mutating func add(_ value: PDFValue) -> PDFValue {
        writer.add(value)
    }

    mutating func copy(_ value: PDFValue, from reader: PDFFileReader? = nil) -> PDFValue {
        writer.copy(value, from: reader ?? content.reader)
    }

    mutating func xobject(_ value: PDFValue, prefix: String) -> String {
        let ref = if case .ref = value { value } else { writer.add(value) }
        let name = _unique(prefix, taken: Set(content.reader.dict(content.reader.dict(content.page["Resources"])["XObject"]).keys))
        xobjects[name] = ref
        return name
    }

    mutating func remove(_ glyphs: [ContentGlyph]) {
        for glyph in glyphs {
            removed.insert(glyph.key)
            stripped.formUnion(glyph.marks)
        }
    }

    mutating func build() throws -> Data {
        let catalog = writer.add(.null)
        let pages = writer.add(.null)
        let page = writer.add(.null)
        let reader = content.reader
        var resources = _copied(reader.dict(content.page["Resources"]).filter { $0.key != "XObject" })
        let (body, additions, used) = try _rewrite([])
        var objects = _copied(reader.dict(reader.dict(content.page["Resources"])["XObject"]).filter { used.contains($0.key) })
        objects.merge(additions) { _, new in new }
        objects.merge(xobjects) { _, new in new }
        if !objects.isEmpty { resources["XObject"] = .dict(objects) }
        var stream = Data("q\n".utf8)
        stream.append(body)
        stream.append(contentsOf: Array("\nQ\n".utf8))
        stream.append(appended)
        let contents = writer.add(.stream(["Filter": .name("FlateDecode")], PDFFileReader.deflate(stream)))
        var dict: [String: PDFValue] = ["Type": .name("Page"), "Parent": pages, "Contents": contents, "Resources": .dict(resources)]
        for key in ["MediaBox", "CropBox", "BleedBox", "TrimBox", "ArtBox", "Rotate", "UserUnit", "Group"] {
            if let value = content.page[key] { dict[key] = writer.copy(value, from: reader) }
        }
        writer.set(page, to: .dict(dict))
        writer.set(pages, to: .dict(["Type": .name("Pages"), "Kids": .array([page]), "Count": .int(1)]))
        writer.set(catalog, to: .dict(["Type": .name("Catalog"), "Pages": pages]))
        return writer.data(root: catalog)
    }

    private mutating func _copied(_ dict: [String: PDFValue]) -> [String: PDFValue] {
        dict.mapValues { writer.copy($0, from: content.reader) }
    }

    private func _unique(_ prefix: String, taken: Set<String>) -> String {
        var index = 1
        while taken.contains("\(prefix)\(index)") || xobjects["\(prefix)\(index)"] != nil {
            index += 1
        }
        return "\(prefix)\(index)"
    }

    private mutating func _rewrite(_ usage: [Int]) throws -> (Data, [String: PDFValue], Set<String>) {
        guard let stream = content.streams[usage] else { return (Data(), [:], []) }
        let reader = content.reader
        let bytes = stream.data
        var keys = Set(removed.map(\.op)).union(dropped).union(stripped)
        keys.formUnion(replaced.keys)
        keys.formUnion(images.keys)
        let touched = Set(keys.map(\.usage))
        let glyphs = Dictionary(grouping: content.glyphs.filter { $0.key.op.usage == usage }, by: \.key.op)
        var additions: [String: PDFValue] = [:]
        let taken = Set(reader.dict(stream.resources["XObject"]).keys)
        var out = Data()
        var used: Set<String> = []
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
                replacement = _marked(op, resources: stream.resources)
            } else if op.name == "Do", let name = op.operands.first?.name {
                if let image = images[key] {
                    let fresh = _name("Im", taken: taken, additions: additions)
                    additions[fresh] = image
                    replacement = Data("/\(fresh) Do".utf8)
                } else if touched.contains(where: { $0.count > usage.count && Array($0.prefix(usage.count + 1)) == usage + [index] }) {
                    let fresh = _name("Fm", taken: taken, additions: additions)
                    additions[fresh] = try _form(name, usage: usage + [index], resources: stream.resources)
                    replacement = Data("/\(fresh) Do".utf8)
                } else {
                    used.insert(name)
                }
            } else if op.name == "Q", depth == 0 {
                replacement = Data()
            }
            let kept = replacement ?? Data(bytes[bytes.startIndex + op.range.lowerBound ..< bytes.startIndex + op.range.upperBound])
            if !kept.isEmpty {
                if op.name == "q" { depth += 1 }
                if op.name == "Q" { depth -= 1 }
            }
            out.append(bytes[cursor ..< bytes.startIndex + op.range.lowerBound])
            out.append(kept)
            cursor = bytes.startIndex + op.range.upperBound
        }
        out.append(bytes[cursor...])
        out.append(contentsOf: Array(String(repeating: "\nQ", count: max(0, depth)).utf8))
        return (out, additions, used)
    }

    private func _name(_ prefix: String, taken: Set<String>, additions: [String: PDFValue]) -> String {
        _unique(prefix, taken: taken.union(additions.keys))
    }

    private mutating func _form(_ name: String, usage: [Int], resources: [String: PDFValue]) throws -> PDFValue {
        let reader = content.reader
        let ref = reader.dict(resources["XObject"])[name]
        guard case let .stream(dict, _) = reader.resolve(ref) else { throw PDFFileReader.Unsupported() }
        let (body, additions, used) = try _rewrite(usage)
        var copy = _copied(dict.filter { !["Length", "Filter", "DecodeParms", "Resources"].contains($0.key) })
        var own = _copied((content.streams[usage]?.resources ?? [:]).filter { $0.key != "XObject" })
        var objects = _copied(reader.dict(content.streams[usage]?.resources["XObject"]).filter { used.contains($0.key) })
        objects.merge(additions) { _, new in new }
        own["XObject"] = .dict(objects)
        copy["Resources"] = .dict(own)
        copy["Filter"] = .name("FlateDecode")
        return writer.add(.stream(copy, PDFFileReader.deflate(body)))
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

    private mutating func _marked(_ op: ContentOp, resources: [String: PDFValue]) -> Data? {
        guard let tag = op.operands.first?.name, let last = op.operands.last else { return nil }
        var properties = last.dict ?? content.reader.dict(content.reader.dict(resources["Properties"])[last.name ?? ""])
        properties["ActualText"] = nil
        var out = PDFValue.name(tag).serialized
        out.append(0x20)
        PDFValue.dict(_copied(properties)).write(to: &out)
        out.append(contentsOf: Array(" BDC".utf8))
        return out
    }
}
