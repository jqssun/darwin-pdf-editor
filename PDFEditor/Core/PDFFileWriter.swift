import CoreGraphics
import CryptoKit
import Foundation

extension PDFStore {
    enum Protection {
        case kept
        case none
        case password(user: String, owner: String, permissions: CGPDFAccessPermissions)
    }

    func data() -> Data {
        let parts = parts()
        return parts.dropFirst().reduce(parts[0], +)
    }

    func parts() -> [Data] {
        guard let reader, let start = reader.startxref else { return [rewritten()] }
        if _changed(since: reader).isEmpty, trailer == reader.trailer { return [reader.bytes] }
        return [reader.bytes, _update(to: reader, previous: start)]
    }

    func saved() -> Data {
        rewrite ? rewritten() : data()
    }

    func rewritten(_ protection: Protection = .kept) -> Data {
        let encryptNum = trailer["Encrypt"]?.ref
        var kept: Set<Int> = []
        var queue = ["Root", "Info"].compactMap { trailer[$0]?.ref }
        while let num = queue.popLast() {
            guard !kept.contains(num), num != encryptNum, let value = object(num) else { continue }
            kept.insert(num)
            value.refs(into: &queue)
        }
        var security: SecurityHandler?
        var encrypt: [String: PDFValue]?
        switch protection {
        case .kept:
            security = _sealing(reader?.security)
            encrypt = dict(trailer["Encrypt"]).isEmpty ? nil : dict(trailer["Encrypt"])
        case .none:
            security = nil
        case let .password(user, owner, permissions):
            let made = SecurityHandler.make(user: user, owner: owner, permissions: permissions)
            security = _sealing(made.0)
            encrypt = made.1
        }
        // edited files keep source version
        let version = if case .password = protection { "2.0" }
        else { version ?? reader.map { $0.version.isEmpty ? "1.7" : $0.version } ?? "2.0" }
        var out = Data("%PDF-\(version)\n%".utf8)
        out.append(contentsOf: [0xE2, 0xE3, 0xCF, 0xD3, 0x0A])
        var offsets: [(num: Int, offset: Int, gen: Int)] = []
        for num in kept.sorted() {
            guard let value = object(num) else { continue }
            let gen = generation(num)
            offsets.append((num, out.count, gen))
            _write(security?.encrypted(value, num: num, gen: gen) ?? value, num: num, gen: gen, to: &out)
        }
        var tail: [String: PDFValue] = ["Root": trailer["Root"] ?? .null]
        tail["Info"] = trailer["Info"].flatMap { kept.contains($0.ref ?? -1) ? $0 : nil }
        if let encrypt, security != nil {
            let num = encryptNum.flatMap { kept.contains($0) ? nil : $0 } ?? max(
                reader?.size ?? 0,
                (edits.keys.max() ?? 0) + 1,
                (kept.max() ?? 0) + 1
            )
            offsets.append((num, out.count, 0))
            _write(.dict(encrypt), num: num, gen: 0, to: &out)
            tail["Encrypt"] = .ref(num, 0)
        }
        tail["Size"] = .int((offsets.map(\.num).max() ?? 0) + 1)
        let keeping = if case .kept = protection { true } else { false }
        tail["ID"] = _id(after: out.count, keeping: keeping)
        let start = out.count
        out.append(Self._table(offsets, full: true))
        out.append(contentsOf: Array("trailer\n".utf8))
        PDFValue.dict(tail).write(to: &out)
        out.append(contentsOf: Array("\nstartxref\n\(start)\n%%EOF\n".utf8))
        return out
    }

    private func _sealing(_ security: SecurityHandler?) -> SecurityHandler? {
        var security = security
        security?.document = catalog["Metadata"]?.ref
        return security
    }

    private func _update(to reader: PDFFileReader, previous: Int) -> Data {
        let base = reader.bytes.count
        var out = Data()
        if reader.bytes.last != 0x0A, reader.bytes.last != 0x0D { out.append(0x0A) }
        let encryptNum = trailer["Encrypt"]?.ref
        let security = _sealing(reader.security)
        var offsets: [(num: Int, offset: Int, gen: Int)] = []
        for num in _changed(since: reader) {
            guard let value = object(num) else { continue }
            let gen = generation(num)
            offsets.append((num, base + out.count, gen))
            let stored = num == encryptNum ? value : security?.encrypted(value, num: num, gen: gen) ?? value
            _write(stored, num: num, gen: gen, to: &out)
        }
        var tail = trailer
        tail["Size"] = .int(max(reader.size, (offsets.map(\.num).max() ?? 0) + 1))
        tail["Prev"] = .int(previous)
        tail["ID"] = _id(after: base + out.count, keeping: true)
        let start = base + out.count
        if reader.usesStreams {
            let num = tail["Size"]?.int ?? reader.size
            offsets.append((num, start, 0))
            tail["Size"] = .int(num + 1)
            _write(Self._stream(offsets, trailer: tail), num: num, gen: 0, to: &out)
        } else {
            out.append(Self._table(offsets, full: false))
            out.append(contentsOf: Array("trailer\n".utf8))
            PDFValue.dict(tail).write(to: &out)
            out.append(0x0A)
        }
        out.append(contentsOf: Array("startxref\n\(start)\n%%EOF\n".utf8))
        return out
    }

    private func _changed(since reader: PDFFileReader) -> [Int] {
        let size = reader.size
        var out: Set<Int> = []
        var queue: [Int] = []
        for (num, value) in edits where num < size && value != reader.object(num) {
            out.insert(num)
            value.refs(into: &queue)
        }
        for value in trailer.values {
            value.refs(into: &queue)
        }
        while let num = queue.popLast() {
            guard num >= size, edits[num] != nil, out.insert(num).inserted, let value = edits[num] else { continue }
            value.refs(into: &queue)
        }
        return out.sorted()
    }

    private func _write(_ value: PDFValue, num: Int, gen: Int, to out: inout Data) {
        out.append(contentsOf: Array("\(num) \(gen) obj\n".utf8))
        value.write(to: &out)
        out.append(contentsOf: Array("\nendobj\n".utf8))
    }

    private func _id(after size: Int, keeping: Bool) -> PDFValue {
        var seed = Data("\(Date().timeIntervalSince1970) \(size) \(UUID().uuidString)".utf8)
        seed.append(contentsOf: (0 ..< 16).map { _ in UInt8.random(in: 0 ... 255) })
        let fresh = Data(Insecure.MD5.hash(data: seed))
        let legacy = (reader?.security?.revision ?? 6) < 5 && trailer["ID"] == nil
        let first = keeping ? legacy ? Data() : resolve(trailer["ID"]).array?.first.flatMap { resolve($0).data } : nil
        return .array([.string(first ?? fresh), .string(fresh)])
    }

    private static func _table(_ offsets: [(num: Int, offset: Int, gen: Int)], full: Bool) -> Data {
        var rows = offsets.sorted { $0.num < $1.num }.map { (num: $0.num, offset: $0.offset, gen: $0.gen, free: false) }
        if full {
            let used = Set(rows.map(\.num))
            let top = rows.last?.num ?? 0
            let gaps = (1 ... max(top, 1)).filter { !used.contains($0) && $0 <= top }
            let free = zip([0] + gaps, gaps + [0]).map { num, next in (num: num, offset: next, gen: num == 0 ? 65535 : 1, free: true) }
            rows = (rows + free).sorted { $0.num < $1.num }
        }
        var out = Data("xref\n".utf8)
        var index = 0
        while index < rows.count {
            var end = index + 1
            while end < rows.count, rows[end].num == rows[end - 1].num + 1 {
                end += 1
            }
            out.append(contentsOf: "\(rows[index].num) \(end - index)\n".utf8)
            for row in rows[index ..< end] {
                out.append(Data(format: row.free ? "%010ld %05ld f\r\n" : "%010ld %05ld n\r\n", row.offset, row.gen))
            }
            index = end
        }
        return out
    }

    private static func _stream(_ offsets: [(num: Int, offset: Int, gen: Int)], trailer: [String: PDFValue]) -> PDFValue {
        let sorted = offsets.sorted { $0.num < $1.num }
        let largest = sorted.map(\.offset).max() ?? 0
        var wide = 1
        while largest >> (wide * 8) > 0 {
            wide += 1
        }
        var rows = Data()
        var index: [PDFValue] = []
        var start = 0
        for (position, entry) in sorted.enumerated() {
            if position == 0 || entry.num != sorted[position - 1].num + 1 {
                if position > 0 { index += [.int(sorted[start].num), .int(position - start)] }
                start = position
            }
            rows.append(1)
            rows.append(contentsOf: (0 ..< wide).reversed().map { UInt8(truncatingIfNeeded: entry.offset >> ($0 * 8)) })
            rows.append(contentsOf: [UInt8(truncatingIfNeeded: entry.gen >> 8), UInt8(truncatingIfNeeded: entry.gen)])
        }
        if !sorted.isEmpty { index += [.int(sorted[start].num), .int(sorted.count - start)] }
        var dict = trailer
        dict["Type"] = .name("XRef")
        dict["W"] = .array([.int(1), .int(wide), .int(2)])
        dict["Index"] = .array(index)
        return .flate(rows, dict)
    }
}

extension PDFStore {
    static func page(_ box: CGRect, content: Data, resources: (PDFStore) -> [String: PDFValue]) -> Data {
        let store = blank()
        let page = store.add(.dict([
            "Type": .name("Page"), "MediaBox": .rect(box), "Resources": .dict(resources(store)), "Contents": store.add(.flate(content))
        ]))
        Doc(store: store).insert([page], at: 0)
        return store.rewritten(.none)
    }
}

extension Page {
    func standalone() -> Data {
        let target = PDFStore.blank()
        var own = portable
        for key in ["Annots", "B", "StructParents", "Tabs", "AA", "Thumb", "PieceInfo"] {
            own[key] = nil
        }
        let copied = target.add(target.copy(.dict(own), from: store, skip: ["Parent", "P"]))
        Doc(store: target).insert([copied], at: 0)
        return target.rewritten(.none)
    }

    func standalone(after edit: () throws -> Void) -> Data? {
        var data: Data?
        guard let diff = try? store.record({
            try edit()
            data = standalone()
        }) else { return nil }
        store.apply(diff)
        return data
    }
}
