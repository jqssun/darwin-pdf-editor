import Foundation

final class PDFFileReader {
    struct Unsupported: Error {}

    private(set) var objects: [Int: PDFValue] = [:]
    private(set) var trailer: [String: PDFValue] = [:]
    private(set) var security: SecurityHandler?
    private var generations: [Int: Int] = [:]
    private let bytes: [UInt8]

    init(data: Data, password: String = "") throws {
        bytes = [UInt8](data)
        _scan()
        if let encrypt = trailer["Encrypt"] {
            let id = resolve(trailer["ID"]).array?.first?.data ?? Data()
            guard let security = SecurityHandler(dict(encrypt), id: id, password: password) else { throw Unsupported() }
            self.security = security
            for (num, value) in objects where encrypt != .ref(num, generations[num] ?? 0) {
                objects[num] = security.decrypted(value, num: num, gen: generations[num] ?? 0)
            }
        }
        _expandObjectStreams()
        guard trailer["Root"] != nil else { throw Unsupported() }
    }

    func resolve(_ value: PDFValue?) -> PDFValue {
        var current = value ?? .null
        var hops = 0
        while case let .ref(num, _) = current, hops < 32 {
            current = objects[num] ?? .null
            hops += 1
        }
        return current
    }

    func dict(_ value: PDFValue?) -> [String: PDFValue] {
        resolve(value).dict ?? [:]
    }

    func decoded(_ value: PDFValue?) throws -> Data {
        guard case let .stream(info, raw) = resolve(value) else { throw Unsupported() }
        var data = raw
        let filters = resolve(info["Filter"]).array ?? [resolve(info["Filter"])].filter { $0 != .null }
        for filter in filters {
            switch resolve(filter).name {
            case "FlateDecode", "Fl":
                if let predictor = dict(info["DecodeParms"])["Predictor"]?.int, predictor > 1 { throw Unsupported() }
                data = try Self.inflate(data)
            case "ASCIIHexDecode", "AHx":
                data = Self._hex(data)
            default:
                throw Unsupported()
            }
        }
        return data
    }

    var pages: [[String: PDFValue]] {
        _pages.map(\.dict)
    }

    var pageRefs: [Int?] {
        _pages.map(\.ref)
    }

    var acroForm: [String: PDFValue] {
        dict(dict(trailer["Root"])["AcroForm"])
    }

    /// every page's annotation refs
    var annotationRefs: [(page: Int, annot: Int)] {
        pageRefs.compactMap(\.self).flatMap { page in
            (resolve(dict(.ref(page, 0))["Annots"]).array ?? []).compactMap(\.ref).map { (page, $0) }
        }
    }

    private var _pages: [(ref: Int?, dict: [String: PDFValue])] {
        var out: [(ref: Int?, dict: [String: PDFValue])] = []
        _collect(dict(trailer["Root"])["Pages"], inherited: [:], into: &out, depth: 0)
        return out
    }

    static func inflate(_ data: Data) throws -> Data {
        var body = data
        if body.count > 2, body[body.startIndex] & 0x0F == 8, (Int(body[body.startIndex]) << 8 | Int(body[body.startIndex + 1])) % 31 == 0 {
            body = body.dropFirst(2)
        }
        return try (Data(body) as NSData).decompressed(using: .zlib) as Data
    }

    static func deflate(_ data: Data) -> Data {
        var out = Data([0x78, 0x9C])
        out.append((try? (data as NSData).compressed(using: .zlib) as Data) ?? Data())
        var a: UInt32 = 1, b: UInt32 = 0
        for chunk in stride(from: 0, to: data.count, by: 5552) {
            for byte in data[data.startIndex + chunk ..< data.startIndex + min(chunk + 5552, data.count)] {
                a += UInt32(byte)
                b += a
            }
            a %= 65521
            b %= 65521
        }
        let adler = b << 16 | a
        out.append(contentsOf: [UInt8(adler >> 24), UInt8(adler >> 16 & 0xFF), UInt8(adler >> 8 & 0xFF), UInt8(adler & 0xFF)])
        return out
    }

    private static let inheritable = ["Resources", "MediaBox", "CropBox", "Rotate"]

    private func _collect(
        _ node: PDFValue?,
        inherited: [String: PDFValue],
        into out: inout [(ref: Int?, dict: [String: PDFValue])],
        depth: Int
    ) {
        let info = dict(node)
        guard depth < 64 else { return }
        var carried = inherited
        for key in Self.inheritable {
            if let value = info[key] { carried[key] = value }
        }
        if let kids = resolve(info["Kids"]).array {
            for kid in kids {
                _collect(kid, inherited: carried, into: &out, depth: depth + 1)
            }
        } else {
            out.append((node?.ref, info.merging(carried) { own, _ in own }))
        }
    }

    private static func _hex(_ data: Data) -> Data {
        var lexer = PDFLexer([UInt8(ascii: "<")] + [UInt8](data) + [UInt8(ascii: ">")])
        if case let (.string(decoded), _)? = try? lexer.next() { return decoded }
        return Data()
    }

    private func _scan() {
        var lexer = PDFLexer(bytes)
        var last: [PDFLexer.Token] = []
        while lexer.pos < bytes.count {
            guard let (token, _) = try? lexer.next() else {
                lexer.pos += 1
                continue
            }
            defer {
                last.append(token)
                if last.count > 2 { last.removeFirst() }
            }
            switch token {
            case .keyword("obj"):
                guard last.count == 2, case let .number(num, true) = last[0], case let .number(gen, true) = last[1] else { continue }
                guard let value = try? lexer.value() else { continue }
                let saved = lexer.pos
                if case (.keyword("stream"), _)? = try? lexer.next(), let dict = value.dict {
                    objects[Int(num)] = .stream(dict, _streamData(dict, lexer: &lexer))
                } else {
                    lexer.pos = saved
                    objects[Int(num)] = value
                }
                generations[Int(num)] = Int(gen)
                if value["Type"]?.name == "XRef", let dict = value.dict {
                    trailer.merge(dict) { _, new in new }
                }
                last = []
            case .keyword("trailer"):
                if let dict = (try? lexer.value())?.dict {
                    trailer.merge(dict) { _, new in new }
                }
                last = []
            default:
                break
            }
        }
    }

    private func _streamData(_ dict: [String: PDFValue], lexer: inout PDFLexer) -> Data {
        var start = lexer.pos
        if start < bytes.count, bytes[start] == 0x0D { start += 1 }
        if start < bytes.count, bytes[start] == 0x0A { start += 1 }
        let marker = Array("endstream".utf8)
        if let length = resolve(dict["Length"]).int, length >= 0, start + length <= bytes.count {
            var end = start + length
            while end < bytes.count, PDFLexer.isWhite(bytes[end]) {
                end += 1
            }
            if bytes[end ..< min(end + marker.count, bytes.count)].elementsEqual(marker) {
                lexer.pos = end + marker.count
                return Data(bytes[start ..< start + length])
            }
        }
        var end = start
        while end + marker.count <= bytes.count, !bytes[end ..< end + marker.count].elementsEqual(marker) {
            end += 1
        }
        lexer.pos = min(end + marker.count, bytes.count)
        var stop = end
        if stop > start, bytes[stop - 1] == 0x0A { stop -= 1 }
        if stop > start, bytes[stop - 1] == 0x0D { stop -= 1 }
        return Data(bytes[start ..< max(start, stop)])
    }

    private func _expandObjectStreams() {
        let streams = objects.values.filter { $0["Type"]?.name == "ObjStm" }
        for stream in streams {
            guard let data = try? decoded(stream), let count = stream["N"]?.int, let first = stream["First"]?.int else { continue }
            let body = [UInt8](data)
            var header = PDFLexer(body)
            var entries: [(Int, Int)] = []
            for _ in 0 ..< count {
                guard case let .int(num)? = try? header.value(), case let .int(offset)? = try? header.value() else { break }
                entries.append((num, offset))
            }
            for (num, offset) in entries where objects[num] == nil {
                var lexer = PDFLexer(body, at: first + offset)
                if let value = try? lexer.value() { objects[num] = value }
            }
        }
    }
}
