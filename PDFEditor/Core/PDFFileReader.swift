import Foundation

final class PDFFileReader: PDFObjects {
    struct Unsupported: Error {}
    struct Locked: Error {}

    enum Entry: Equatable {
        case free
        case plain(offset: Int, gen: Int)
        case packed(stream: Int, index: Int)
    }

    private struct _Section {
        var entries: [Int: Entry]
        var trailer: [String: PDFValue]
        let stream: Bool
    }

    private struct _Pack {
        let body: Data
        let first: Int
        let pairs: [(num: Int, offset: Int)]
    }

    private static let sectionKeys: Set = [
        "Prev",
        "XRefStm",
        "Type",
        "W",
        "Index",
        "Length",
        "Filter",
        "DecodeParms",
        "F",
        "FFilter",
        "FDecodeParms",
        "DL"
    ]
    private static let _nesting = 32

    let bytes: Data
    let version: String
    private(set) var trailer: [String: PDFValue] = [:]
    private(set) var entries: [Int: Entry] = [:]
    private(set) var security: SecurityHandler?
    private(set) var startxref: Int?
    private(set) var size = 0
    private(set) var usesStreams = false
    private var cache: [Int: PDFValue] = [:]
    private var packs: [Int: _Pack] = [:]
    private var loading: Set<Int> = []
    private var scanned: [Int: Int]?
    private var pending: [(num: Int, at: Int)] = []
    private var encryptNum: Int?
    private let header: Int

    init(data: Data, password: String = "") throws {
        bytes = data.rebased
        header = Self._find(Array("%PDF-".utf8), in: bytes, from: 0, to: min(bytes.count, 1024)) ?? 0
        let digits = bytes.dropFirst(header + 5).prefix { $0 == UInt8(ascii: ".") || (0x30 ... 0x39).contains($0) }
        version = String(decoding: digits, as: UTF8.self)
        if header != 0 || !_loadXref() || trailer["Root"] == nil {
            _scan()
        }
        if let encrypt = trailer["Encrypt"] {
            encryptNum = encrypt.ref
            let id = resolve(trailer["ID"]).array?.first?.data ?? Data()
            var security = try SecurityHandler(dict(encrypt), id: id, password: password)
            cache = [:]
            packs = [:]
            self.security = security
            security.document = dict(trailer["Root"])["Metadata"]?.ref
            self.security = security
            cache = [:]
        }
        _unpack()
        if dict(trailer["Root"]).isEmpty, !isRepaired {
            _scan()
            _unpack()
        }
        if dict(trailer["Root"]).isEmpty,
           let root = entries.keys.sorted().first(where: { resolve(.ref($0, 0))["Type"]?.name == "Catalog" })
        {
            trailer["Root"] = .ref(root, generation(root))
        }
        guard !dict(trailer["Root"]).isEmpty else { throw Unsupported() }
        size = max(trailer["Size"]?.int ?? 0, (entries.keys.max() ?? 0) + 1)
    }

    var isRepaired: Bool {
        startxref == nil
    }

    func generation(_ num: Int) -> Int {
        if case let .plain(_, gen)? = entries[num] { gen } else { 0 }
    }

    func object(_ num: Int) -> PDFValue? {
        if let hit = cache[num] { return hit }
        guard let entry = entries[num], loading.count < Self._nesting, loading.insert(num).inserted else { return nil }
        defer { loading.remove(num) }
        let value: PDFValue?
        switch entry {
        case .free:
            return nil
        case let .plain(offset, gen):
            let parsed = _parse(at: offset, num: num) ?? _rescue(num)
            value = parsed.map { num == encryptNum ? $0 : security?.decrypted($0, num: num, gen: gen) ?? $0 }
        case let .packed(stream, index):
            value = _packed(num, stream: stream, index: index)
        }
        if let value { cache[num] = value }
        return value
    }

    private func _loadXref() -> Bool {
        guard let start = _startxref() else { return false }
        var at: Int? = start
        var visited: Set<Int> = []
        var newest = true
        while let offset = at, visited.insert(offset).inserted {
            guard let section = _section(at: offset) else { return false }
            if newest { usesStreams = section.stream }
            newest = false
            _merge(section.entries)
            if let stream = section.trailer["XRefStm"]?.int, let hybrid = _section(at: stream) {
                _merge(hybrid.entries)
            }
            for (key, value) in section.trailer where trailer[key] == nil && !Self.sectionKeys.contains(key) {
                trailer[key] = value
            }
            at = section.trailer["Prev"]?.int
        }
        startxref = start
        return true
    }

    private func _merge(_ section: [Int: Entry]) {
        if entries.isEmpty {
            entries = section
        } else {
            entries.merge(section) { newer, _ in newer }
        }
    }

    private func _startxref() -> Int? {
        let marker = Array("startxref".utf8)
        guard let at = Self._find(marker, in: bytes, from: max(0, bytes.count - 4096), to: bytes.count, last: true) else { return nil }
        var lexer = PDFLexer(bytes, at: at + marker.count)
        guard case let (.number(value, true), _)? = try? lexer.next(), value >= 0, Int(value) < bytes.count else { return nil }
        return Int(value)
    }

    private func _section(at offset: Int) -> _Section? {
        guard offset >= 0, offset < bytes.count else { return nil }
        var lexer = PDFLexer(bytes, at: offset)
        lexer.skipWhite()
        if bytes[lexer.pos...].starts(with: "xref".utf8) {
            lexer.pos += 4
            return _table(&lexer)
        }
        guard let value = _parse(at: offset, num: nil), case let .stream(dict, raw) = value, dict["Type"]?.name == "XRef",
              let widths = dict["W"]?.array?.compactMap(\.int), widths.count >= 3, widths.allSatisfy({ (0 ... 8).contains($0) }),
              widths.reduce(0, +) > 0,
              let data = try? PDFFilter.decode(raw, filters: _names(dict["Filter"]), parms: _parms(dict["DecodeParms"]))
        else { return nil }
        let row = widths.reduce(0, +)
        let size = dict["Size"]?.int ?? 0
        let index = dict["Index"]?.array?.compactMap(\.int) ?? [0, size]
        let body = [UInt8](data)
        var entries: [Int: Entry] = [:]
        entries.reserveCapacity(body.count / row)
        var pos = 0
        for pair in stride(from: 0, to: index.count - 1, by: 2) where index[pair] >= 0 && index[pair + 1] >= 0 {
            for num in index[pair] ..< index[pair] + min(index[pair + 1], body.count / row) {
                guard pos + row <= body.count else { break }
                var fields: [Int] = []
                var at = pos
                for width in widths.prefix(3) {
                    fields.append(body[at ..< at + width].reduce(0) { $0 << 8 | Int($1) })
                    at += width
                }
                pos += row
                switch widths[0] == 0 ? 1 : fields[0] {
                case 0: entries[num] = .free
                case 1: entries[num] = .plain(offset: fields[1], gen: fields[2])
                case 2: entries[num] = .packed(stream: fields[1], index: fields[2])
                default: entries[num] = .free
                }
            }
        }
        return _Section(entries: entries, trailer: dict, stream: true)
    }

    private func _table(_ lexer: inout PDFLexer) -> _Section? {
        var entries: [Int: Entry] = [:]
        while true {
            guard let (token, _) = try? lexer.next() else { return nil }
            if token == .keyword("trailer") {
                guard let trailer = (try? lexer.value())?.dict else { return nil }
                return _Section(entries: entries, trailer: trailer, stream: false)
            }
            guard case let .number(start, true) = token, case let (.number(count, true), _)? = try? lexer.next(),
                  start >= 0, count >= 0, count <= Double(bytes.count / 18) else { return nil }
            var first = Int(start)
            entries.reserveCapacity(entries.count + Int(count))
            for index in 0 ..< Int(count) {
                guard case let (.number(offset, true), _)? = try? lexer.next(), case let (.number(gen, true), _)? = try? lexer.next(),
                      case let (.keyword(kind), _)? = try? lexer.next() else { return nil }
                if index == 0, first == 1, kind == "f", offset == 0, gen == 65535 { first = 0 }
                if kind == "n", offset > 0 {
                    entries[first + index] = .plain(offset: Int(offset), gen: Int(gen))
                } else if kind == "f" {
                    entries[first + index] = .free
                }
            }
        }
    }

    private func _parse(at offset: Int, num: Int?) -> PDFValue? {
        guard offset >= 0, offset < bytes.count else { return nil }
        var lexer = PDFLexer(bytes, at: offset)
        guard case let (.number(found, true), _)? = try? lexer.next(), num.map({ Int(found) == $0 }) ?? true,
              case (.number(_, true), _)? = try? lexer.next(), case (.keyword("obj"), _)? = try? lexer.next(),
              let value = try? lexer.value() else { return nil }
        let saved = lexer.pos
        if case (.keyword("stream"), _)? = try? lexer.next(), let dict = value.dict {
            return .stream(dict, _streamData(dict, lexer: &lexer))
        }
        lexer.pos = saved
        return value
    }

    private func _streamData(_ dict: [String: PDFValue], lexer: inout PDFLexer) -> Data {
        var start = lexer.pos
        if start < bytes.count, bytes[start] == 0x0D { start += 1 }
        if start < bytes.count, bytes[start] == 0x0A { start += 1 }
        let marker = Array("endstream".utf8)
        if let length = resolve(dict["Length"]).int, length >= 0, length <= bytes.count - start {
            var end = start + length
            while end < bytes.count, PDFLexer.isWhite(bytes[end]) {
                end += 1
            }
            if bytes[end ..< min(end + marker.count, bytes.count)].elementsEqual(marker) {
                lexer.pos = end + marker.count
                return Data(bytes[start ..< start + length])
            }
        }
        let end = Self._find(marker, in: bytes, from: start, to: bytes.count) ?? bytes.count
        lexer.pos = min(end + marker.count, bytes.count)
        var stop = end
        if stop > start, bytes[stop - 1] == 0x0A { stop -= 1 }
        if stop > start, bytes[stop - 1] == 0x0D { stop -= 1 }
        return Data(bytes[start ..< max(start, stop)])
    }

    private func _packed(_ num: Int, stream: Int, index: Int) -> PDFValue? {
        guard let pack = _pack(stream) else { return nil }
        let pair = index < pack.pairs.count && pack.pairs[index].num == num ? pack.pairs[index] : pack.pairs.first { $0.num == num }
        guard let pair else { return nil }
        var lexer = PDFLexer(pack.body, at: pack.first + pair.offset)
        return try? lexer.value()
    }

    private func _pack(_ stream: Int) -> _Pack? {
        if let hit = packs[stream] { return hit }
        guard case let .stream(info, _)? = object(stream), let data = try? decoded(.ref(stream, 0)),
              let count = resolve(info["N"]).int, let first = resolve(info["First"]).int, count >= 0, first >= 0 else { return nil }
        var lexer = PDFLexer(data)
        var pairs: [(num: Int, offset: Int)] = []
        for _ in 0 ..< count {
            guard case let .int(num)? = try? lexer.value(), case let .int(offset)? = try? lexer.value(), offset >= 0 else { break }
            pairs.append((num, offset))
        }
        let pack = _Pack(body: lexer.bytes, first: first, pairs: pairs)
        packs[stream] = pack
        return pack
    }

    private func _rescue(_ num: Int) -> PDFValue? {
        if scanned == nil {
            scanned = [:]
            var found: [Int: Int] = [:]
            _walk { num, _, offset, _ in found[num] = offset }
            scanned = found
        }
        return scanned?[num].flatMap { _parse(at: $0, num: num) }
    }

    private func _scan() {
        var found: [Int: Entry] = [:]
        var tail: [String: PDFValue] = [:]
        _walk { num, gen, offset, value in
            found[num] = .plain(offset: offset, gen: gen)
            switch value?["Type"]?.name {
            case "ObjStm": pending.append((num, offset))
            case "XRef": tail.merge(value?.dict ?? [:]) { _, new in new }
            default: break
            }
        } trailer: { dict in
            tail.merge(dict) { _, new in new }
        }
        entries = found
        cache = [:]
        packs = [:]
        startxref = nil
        trailer = tail.filter { !Self.sectionKeys.contains($0.key) }
    }

    private func _unpack() {
        var at: [Int: Int] = [:]
        for (num, entry) in entries {
            if case let .plain(offset, _) = entry { at[num] = offset }
        }
        for stream in pending.sorted(by: { $0.at < $1.at }) {
            guard let pack = _pack(stream.num) else { continue }
            for (index, pair) in pack.pairs.enumerated() where (at[pair.num] ?? -1) < stream.at {
                entries[pair.num] = .packed(stream: stream.num, index: index)
                at[pair.num] = stream.at
            }
        }
        pending = []
    }

    private func _walk(_ visit: (Int, Int, Int, PDFValue?) -> Void, trailer: ([String: PDFValue]) -> Void = { _ in }) {
        var lexer = PDFLexer(bytes)
        var last: [(token: PDFLexer.Token, start: Int)] = []
        while lexer.pos < bytes.count {
            guard let (token, range) = try? lexer.next() else {
                lexer.pos += 1
                continue
            }
            switch token {
            case .keyword("obj"):
                defer { last = [] }
                guard last.count == 2, case let .number(num, true) = last[0].token, case let .number(gen, true) = last[1].token,
                      let value = try? lexer.value() else { continue }
                let saved = lexer.pos
                var stored: PDFValue? = value
                if case (.keyword("stream"), _)? = try? lexer.next(), let dict = value.dict {
                    stored = .stream(dict, _streamData(dict, lexer: &lexer))
                } else {
                    lexer.pos = saved
                }
                visit(Int(num), Int(gen), last[0].start, stored)
            case .keyword("trailer"):
                if let dict = (try? lexer.value())?.dict { trailer(dict) }
                last = []
            default:
                last.append((token, range.lowerBound))
                if last.count > 2 { last.removeFirst() }
            }
        }
    }

    private func _names(_ value: PDFValue?) -> [String] {
        let value = resolve(value)
        return (value.array ?? [value]).compactMap { resolve($0).name }
    }

    private func _parms(_ value: PDFValue?) -> [[String: PDFValue]] {
        let value = resolve(value)
        return (value.array ?? [value]).map { dict($0) }
    }

    private static func _find(_ marker: [UInt8], in bytes: Data, from: Int, to: Int, last: Bool = false) -> Int? {
        guard to - from >= marker.count else { return nil }
        let starts = from ... to - marker.count
        let match = { (index: Int) in bytes[index] == marker[0] && bytes[index ..< index + marker.count].elementsEqual(marker) }
        return last ? starts.reversed().first(where: match) : starts.first(where: match)
    }
}
