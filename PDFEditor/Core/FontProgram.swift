import CoreText
import Foundation

enum FontProgram {
    static func cmaps(_ data: Data) -> [Int: [UInt32: Int]] {
        guard let table = _tables([UInt8](data))?[_tag("cmap")] else { return [:] }
        var out: [Int: [UInt32: Int]] = [:]
        for (id, offset) in _subtables(table) where out[id] == nil {
            out[id] = _codes(table, at: offset)
        }
        return out
    }

    static func cids(_ data: Data) -> [Int: Int]? {
        let bytes = [UInt8](data)
        return _charset(_tables(bytes)?[_tag("CFF ")] ?? bytes)?.cids
    }

    static func mapped(_ data: Data, glyphs: [UInt32: CGGlyph], font: CTFont, name: String) -> Data? {
        let bytes = [UInt8](data)
        if var tables = _tables(bytes) {
            var map: [UInt32: Int] = [:]
            if let table = tables[_tag("cmap")] {
                for (id, offset) in _subtables(table) where id == 0x30001 || id == 0x3000A || id >> 16 == 0 {
                    map.merge(_codes(table, at: offset)) { old, _ in old }
                }
            }
            map.merge(glyphs.mapValues(Int.init)) { _, new in new }
            tables[_tag("cmap")] = _cmap(map)
            if tables[_tag("name")] == nil { tables[_tag("name")] = _name(name) }
            if let cff = tables[_tag("CFF ")] {
                guard let keyed = _keyed(cff) else { return nil }
                tables[_tag("CFF ")] = keyed
            }
            return _sfnt(tables, cff: bytes.starts(with: Array("OTTO".utf8)))
        }
        guard _isCFF(bytes), let keyed = _keyed(bytes) else { return nil }
        var tables = _wrapping(font)
        tables[_tag("CFF ")] = keyed
        tables[_tag("cmap")] = _cmap(glyphs.mapValues(Int.init))
        return _sfnt(tables, cff: true)
    }

    private static func _charset(_ cff: [UInt8]) -> (cids: [Int: Int], range: Range<Int>, count: Int)? {
        guard _isCFF(cff) else { return nil }
        let names = _index(cff, at: cff._u8(2))
        guard let top = _index(cff, at: names.end).items.first else { return nil }
        let dict = _dict(cff, top)
        guard dict[1230] != nil, let charset = dict[15]?.first, charset > 2, charset < cff.count,
              let strings = dict[17]?.first else { return nil }
        let count = _index(cff, at: strings).items.count
        var out: [Int: Int] = [:]
        var gid = 1
        var at = charset + 1
        switch cff._u8(charset) {
        case 0:
            for glyph in 1 ..< max(1, count) {
                out[cff._u16(at)] = glyph
                at += 2
            }
        case let format where format == 1 || format == 2:
            while gid < count, at < cff.count {
                let first = cff._u16(at)
                let left = format == 1 ? cff._u8(at + 2) : cff._u16(at + 2)
                at += format == 1 ? 3 : 4
                for cid in first ... first + left {
                    guard gid < count else { break }
                    out[cid] = gid
                    gid += 1
                }
            }
        default:
            return nil
        }
        return (out, charset ..< min(at, cff.count), count)
    }

    private static func _keyed(_ cff: [UInt8]) -> [UInt8]? {
        guard let charset = _charset(cff), charset.cids.contains(where: { $0.key != $0.value }) else { return cff }
        let left = charset.count - 2
        let ranges = stride(from: 1, to: charset.count, by: 256).flatMap { _be($0, 2) + _be(min(255, charset.count - 1 - $0), 1) }
        let options: [[UInt8]] = [[2] + _be(1, 2) + _be(left, 2), [1] + ranges, [0] + (1 ..< charset.count).flatMap { _be($0, 2) }]
        guard left >= 0, let fit = options.first(where: { $0.count <= charset.range.count }) else { return nil }
        var out = cff
        out.replaceSubrange(charset.range.lowerBound ..< charset.range.lowerBound + fit.count, with: fit)
        return out
    }

    private static func _name(_ name: String) -> [UInt8] {
        let script = String(name.unicodeScalars.filter { (33 ... 126).contains($0.value) && !"[](){}<>/%".unicodeScalars.contains($0) })
        let records: [(Int, [UInt8])] = [(1, script), (2, "Regular"), (4, script), (6, script)].map { id, text in
            (id, text.utf16.flatMap { _be(Int($0), 2) })
        }
        var head = _be(0, 2) + _be(records.count, 2) + _be(6 + 12 * records.count, 2)
        var body: [UInt8] = []
        for (id, text) in records {
            head += _be(3, 2) + _be(1, 2) + _be(0x409, 2) + _be(id, 2) + _be(text.count, 2) + _be(body.count, 2)
            body += text
        }
        return head + body
    }

    private static func _isCFF(_ bytes: [UInt8]) -> Bool {
        bytes.count > 4 && bytes[0] == 1 && bytes[2] >= 4
    }

    private static func _tag(_ name: String) -> Int {
        name.utf8.reduce(0) { $0 << 8 | Int($1) }
    }

    private static func _tables(_ bytes: [UInt8]) -> [Int: [UInt8]]? {
        guard [0x0001_0000, _tag("true"), _tag("OTTO")].contains(bytes._u32(0)) else { return nil }
        var out: [Int: [UInt8]] = [:]
        for index in 0 ..< bytes._u16(4) {
            let record = 12 + 16 * index
            let (offset, length) = (bytes._u32(record + 8), bytes._u32(record + 12))
            guard offset + length <= bytes.count else { continue }
            out[bytes._u32(record)] = Array(bytes[offset ..< offset + length])
        }
        return out
    }

    private static func _subtables(_ table: [UInt8]) -> [(id: Int, offset: Int)] {
        (0 ..< table._u16(2)).map { (table._u32(4 + 8 * $0), table._u32(8 + 8 * $0)) }
    }

    private static func _codes(_ table: [UInt8], at start: Int) -> [UInt32: Int] {
        var out: [UInt32: Int] = [:]
        var budget = 0x11_0000
        func add(_ code: Int, _ glyph: Int) -> Bool {
            budget -= 1
            if glyph != 0, code <= 0x10_FFFF { out[UInt32(code)] = glyph }
            return budget > 0
        }
        switch table._u16(start) {
        case 0:
            for code in 0 ..< 256 {
                _ = add(code, table._u8(start + 6 + code))
            }
        case 4:
            let segments = table._u16(start + 6) / 2
            let (ends, starts) = (start + 14, start + 16 + 2 * segments)
            let (deltas, ranges) = (starts + 2 * segments, starts + 4 * segments)
            for index in 0 ..< segments {
                let (first, last) = (table._u16(starts + 2 * index), table._u16(ends + 2 * index))
                let (delta, range) = (table._u16(deltas + 2 * index), table._u16(ranges + 2 * index))
                guard first <= last, first != 0xFFFF else { continue }
                for code in first ... last {
                    let raw = range == 0 ? code : table._u16(ranges + 2 * index + range + 2 * (code - first))
                    guard add(code, raw == 0 ? 0 : (raw + delta) & 0xFFFF) else { return out }
                }
            }
        case 6:
            let first = table._u16(start + 6)
            for index in 0 ..< table._u16(start + 8) {
                _ = add(first + index, table._u16(start + 10 + 2 * index))
            }
        case 12:
            for index in 0 ..< max(0, min(table._u32(start + 12), (table.count - start) / 12)) {
                let group = start + 16 + 12 * index
                let (first, last, glyph) = (table._u32(group), table._u32(group + 4), table._u32(group + 8))
                guard first <= last, last <= 0x10_FFFF else { continue }
                for code in first ... last {
                    guard add(code, glyph + code - first) else { return out }
                }
            }
        default:
            break
        }
        return out
    }

    private static func _cmap(_ map: [UInt32: Int]) -> [UInt8] {
        var groups: [(first: Int, last: Int, glyph: Int)] = []
        for (code, glyph) in map.sorted(by: { $0.key < $1.key }).map({ (Int($0.key), $0.value) }) {
            if let last = groups.last, last.last + 1 == code, last.glyph + code - last.first == glyph {
                groups[groups.count - 1].last = code
            } else {
                groups.append((code, code, glyph))
            }
        }
        let body = groups.flatMap { _be($0.first, 4) + _be($0.last, 4) + _be($0.glyph, 4) }
        return _be(0, 2) + _be(1, 2) + _be(3, 2) + _be(10, 2) + _be(12, 4)
            + _be(12, 2) + _be(0, 2) + _be(16 + body.count, 4) + _be(0, 4) + _be(groups.count, 4) + body
    }

    private static func _wrapping(_ font: CTFont) -> [Int: [UInt8]] {
        let units = Int(CTFontGetUnitsPerEm(font))
        let sized = CTFontCreateCopyWithAttributes(font, CGFloat(units), nil, nil)
        let count = CTFontGetGlyphCount(sized)
        let glyphs = (0 ..< count).map { CGGlyph(truncatingIfNeeded: $0) }
        var advances = [CGSize](repeating: .zero, count: count)
        CTFontGetAdvancesForGlyphs(sized, .horizontal, glyphs, &advances, count)
        let widths = advances.map { _clamped($0.width, 0 ... 0xFFFF) }
        let box = CTFontGetBoundingBox(sized)
        let traits = CTFontGetSymbolicTraits(sized)
        let style = (traits.contains(.traitBold) ? 1 : 0) | (traits.contains(.traitItalic) ? 2 : 0)
        let edges = [box.minX, box.minY, box.maxX, box.maxY].flatMap { _be(_clamped($0, -0x8000 ... 0x7FFF), 2) }
        let head = _be(0x0001_0000, 4) + _be(0x0001_0000, 4) + _be(0, 4) + _be(0x5F0F_3CF5, 4) + _be(0, 2) + _be(units, 2)
            + _be(0, 16) + edges + _be(style, 2) + _be(3, 2) + _be(2, 2) + _be(0, 4)
        let hhea = _be(0x0001_0000, 4) + _be(_clamped(CTFontGetAscent(sized), 0 ... 0x7FFF), 2)
            + _be(-_clamped(CTFontGetDescent(sized), 0 ... 0x7FFF), 2) + _be(_clamped(CTFontGetLeading(sized), 0 ... 0x7FFF), 2)
            + _be(widths.max() ?? 0, 2) + _be(0, 6) + _be(1, 2) + _be(0, 14) + _be(count, 2)
        return [
            _tag("head"): head, _tag("hhea"): hhea, _tag("hmtx"): widths.flatMap { _be($0, 2) + _be(0, 2) },
            _tag("maxp"): _be(0x5000, 4) + _be(count, 2), _tag("post"): _be(0x0003_0000, 4) + _be(0, 28)
        ]
    }

    private static func _sfnt(_ tables: [Int: [UInt8]], cff: Bool) -> Data {
        var power = 1
        var shift = 0
        while power * 2 <= tables.count {
            power *= 2
            shift += 1
        }
        var head = _be(cff ? _tag("OTTO") : 0x0001_0000, 4) + _be(tables.count, 2) + _be(power * 16, 2) + _be(shift, 2)
            + _be((tables.count - power) * 16, 2)
        var body: [UInt8] = []
        let start = 12 + 16 * tables.count
        for (tag, table) in tables.sorted(by: { $0.key < $1.key }) {
            let padded = table + [UInt8](repeating: 0, count: (4 - table.count % 4) % 4)
            let sum = stride(from: 0, to: padded.count, by: 4).reduce(0) { ($0 + padded._u32($1)) & 0xFFFF_FFFF }
            head += _be(tag, 4) + _be(sum, 4) + _be(start + body.count, 4) + _be(table.count, 4)
            body += padded
        }
        return Data(head + body)
    }

    private static func _index(_ bytes: [UInt8], at start: Int) -> (items: [Range<Int>], end: Int) {
        let count = bytes._u16(start)
        let size = bytes._u8(start + 2)
        guard count > 0, (1 ... 4).contains(size) else { return ([], start + 2) }
        let offsets = (0 ... count).map { item in (0 ..< size).reduce(0) { $0 << 8 | bytes._u8(start + 3 + item * size + $1) } }
        let base = start + 2 + (count + 1) * size
        return (zip(offsets, offsets.dropFirst()).map { base + $0 ..< base + max($0, $1) }, base + (offsets.last ?? 1))
    }

    private static func _dict(_ bytes: [UInt8], _ range: Range<Int>) -> [Int: [Int]] {
        var out: [Int: [Int]] = [:]
        var operands: [Int] = []
        var at = max(0, range.lowerBound)
        let end = min(range.upperBound, bytes.count)
        while at < end {
            let byte = Int(bytes[at])
            at += 1
            switch byte {
            case 0 ... 21:
                out[byte == 12 ? 1200 + bytes._u8(at) : byte] = operands
                operands = []
                if byte == 12 { at += 1 }
            case 28:
                operands.append(Int(Int16(truncatingIfNeeded: bytes._u16(at))))
                at += 2
            case 29:
                operands.append(Int(Int32(truncatingIfNeeded: bytes._u32(at))))
                at += 4
            case 30:
                while at < end, bytes[at] >> 4 != 0xF, bytes[at] & 0xF != 0xF {
                    at += 1
                }
                at += 1
                operands.append(0)
            case 32 ... 246:
                operands.append(byte - 139)
            case 247 ... 250:
                operands.append((byte - 247) * 256 + bytes._u8(at) + 108)
                at += 1
            case 251 ... 254:
                operands.append(-(byte - 251) * 256 - bytes._u8(at) - 108)
                at += 1
            default:
                break
            }
        }
        return out
    }

    private static func _clamped(_ value: CGFloat, _ range: ClosedRange<Int>) -> Int {
        value.isFinite ? min(max(Int(max(-1e9, min(1e9, value.rounded()))), range.lowerBound), range.upperBound) : 0
    }

    private static func _be(_ value: Int, _ size: Int) -> [UInt8] {
        (0 ..< size).reversed().map { UInt8(truncatingIfNeeded: $0 < 8 ? value >> ($0 * 8) : 0) }
    }
}

private extension [UInt8] {
    func _u8(_ at: Int) -> Int {
        indices.contains(at) ? Int(self[at]) : 0
    }

    func _u16(_ at: Int) -> Int {
        _u8(at) << 8 | _u8(at + 1)
    }

    func _u32(_ at: Int) -> Int {
        _u16(at) << 16 | _u16(at + 2)
    }
}
