import AppKit
import PDFKit

struct SignatureMerge {
    private let old: PDFFileReader
    private let new: PDFFileReader
    private let dropped: Set<Int>
    private let frozen: Set<Int>
    private var map: [Int: Int] = [:]
    private var used: Set<Int> = []

    static func merged(_ fresh: Data, onto base: Data, dropping drop: ([String: PDFValue]) -> Bool) -> Data? {
        guard let old = try? PDFFileReader(data: base), old.trailer["Encrypt"] == nil,
              let new = try? PDFFileReader(data: fresh) else { return nil }
        var merge = SignatureMerge(old: old, new: new, drop: drop)
        return merge._run(onto: base)
    }

    private init(old: PDFFileReader, new: PDFFileReader, drop: ([String: PDFValue]) -> Bool) {
        self.old = old
        self.new = new
        dropped = Set(new.objects.compactMap { num, value in value.dict.map(drop) == true ? num : nil })
        frozen = Set(old.signatureFields.filter { $0.value != nil }.flatMap { [$0.ref] + $0.widgets + [$0.value].compactMap(\.self) })
    }

    private mutating func _run(onto base: Data) -> Data {
        var roots = [(new.trailer["Root"] ?? .null, old.trailer["Root"] ?? .null)]
        if let info = new.trailer["Info"], let other = old.trailer["Info"] {
            roots.append((info, other))
        }
        var queue = roots
        while let (a, b) = queue.popLast() {
            _pair(a, b, into: &queue)
        }
        var next = old.nextNumber
        var order: [Int] = []
        var stack = roots.map(\.0).filter { if case let .ref(num, _) = $0 { map[num] != nil } else { false } }
        var seen = Set<Int>()
        while let value = stack.popLast() {
            for num in Self._refs(value) where !dropped.contains(num) && seen.insert(num).inserted {
                order.append(num)
                if map[num] == nil {
                    map[num] = next
                    next += 1
                }
                stack.append(new.objects[num] ?? .null)
            }
        }
        let root = map[Self._num(new.trailer["Root"]) ?? -1]
        var changes: [(Int, PDFValue)] = []
        for num in order {
            guard let target = map[num], !frozen.contains(target) else { continue }
            var value = _translate(new.objects[num] ?? .null)
            if target == root {
                value = _carry(value)
            }
            if let current = old.objects[target], _same(value, current) { continue }
            changes.append((target, value))
        }
        return old.appending(changes.sorted { $0.0 < $1.0 }, to: base)
    }

    private mutating func _pair(_ a: PDFValue, _ b: PDFValue, into queue: inout [(PDFValue, PDFValue)]) {
        switch (a, b) {
        case let (.ref(x, _), .ref(y, _)):
            guard map[x] == nil, !used.contains(y), !dropped.contains(x) else { return }
            map[x] = y
            used.insert(y)
            queue.append((new.objects[x] ?? .null, old.objects[y] ?? .null))
        case (.ref, _):
            queue.append((new.resolve(a), b))
        case (_, .ref):
            queue.append((a, old.resolve(b)))
        case let (.array(xs), .array(ys)):
            var free: [String: [Int]] = [:]
            for (index, item) in ys.enumerated().reversed() {
                free[Self._key(item, old) ?? "", default: []].append(index)
            }
            var left: [Int] = []
            var taken = Set<Int>()
            for (index, item) in xs.enumerated() {
                if let key = Self._key(item, new), let match = free[key]?.popLast() {
                    taken.insert(match)
                    queue.append((item, ys[match]))
                } else {
                    left.append(index)
                }
            }
            let rest = ys.indices.filter { !taken.contains($0) && !frozen.contains(Self._num(ys[$0]) ?? -1) }
            for (x, y) in zip(left, rest) {
                queue.append((xs[x], ys[y]))
            }
        default:
            guard let x = a.dict, let y = b.dict else { return }
            for key in x.keys.sorted() where key != "Length" {
                if let other = y[key] { queue.append((x[key]!, other)) }
            }
        }
    }

    private func _translate(_ value: PDFValue) -> PDFValue {
        switch value {
        case let .ref(num, _): map[num].map { .ref($0, 0) } ?? .null
        case let .array(items): .array(items.filter { !dropped.contains(Self._num($0) ?? -1) }.map(_translate))
        case let .dict(entries): .dict(entries.mapValues(_translate))
        case let .stream(entries, data): .stream(entries.filter { $0.key != "Length" }.mapValues(_translate), data)
        default: value
        }
    }

    private func _carry(_ root: PDFValue) -> PDFValue {
        guard case var .dict(catalog) = root else { return root }
        let base = old.dict(old.trailer["Root"])
        for key in ["Perms", "DSS"] where catalog[key] == nil {
            catalog[key] = base[key]
        }
        if let flags = old.dict(base["AcroForm"])["SigFlags"], case var .dict(form)? = catalog["AcroForm"] {
            form["SigFlags"] = flags
            catalog["AcroForm"] = .dict(form)
        }
        return .dict(catalog)
    }

    private func _same(_ a: PDFValue, _ b: PDFValue) -> Bool {
        guard case let .stream(x, one) = a, case let .stream(y, two) = b else { return a == b }
        let strip = { (dict: [String: PDFValue], keys: Set<String>) in dict.filter { !keys.contains($0.key) } }
        let trim = { (data: Data) in data.prefix(data.count - data.reversed().prefix { $0 == 0x0A || $0 == 0x0D }.count) }
        if strip(x, ["Length"]) == strip(y, ["Length"]), trim(one) == trim(two) { return true }
        guard strip(x, ["Length", "Filter", "DecodeParms"]) == strip(y, ["Length", "Filter", "DecodeParms"]),
              let plain = try? old.decoded(a) else { return false }
        return plain == (try? old.decoded(b))
    }

    private static func _refs(_ value: PDFValue) -> [Int] {
        switch value {
        case let .ref(num, _): [num]
        case let .array(items): items.flatMap(_refs)
        case let .dict(entries): entries.keys.sorted().flatMap { _refs(entries[$0]!) }
        case let .stream(entries, _): entries.keys.sorted().filter { $0 != "Length" }.flatMap { _refs(entries[$0]!) }
        default: []
        }
    }

    private static func _num(_ value: PDFValue?) -> Int? {
        if case let .ref(num, _)? = value { num } else { nil }
    }

    private static func _key(_ value: PDFValue, _ reader: PDFFileReader) -> String? {
        guard _num(value) != nil, let dict = reader.resolve(value).dict else { return nil }
        let rect = dict["Rect"].flatMap { PageContent.rect(reader.resolve($0)) }
            .map { "\(Int($0.minX)),\(Int($0.minY)),\(Int($0.maxX)),\(Int($0.maxY))" }
        let parts = ["Type", "Subtype", "FT", "T", "NM"].map { reader.resolve(dict[$0]).name ?? reader.resolve(dict[$0]).text ?? "" }
        return (parts + [rect ?? ""]).joined(separator: "|")
    }
}

/// saves append instead of rewriting
final class SignedState: @unchecked Sendable {
    private let lock = NSLock()
    private var base: Data?
    private var latest: Data?
    private var signed: Set<String> = []
    private var cached: [SignatureCheck]?

    init(_ data: Data) {
        let checks = DigitalSignature.checks(in: data)
        guard !checks.isEmpty else { return }
        base = data
        latest = data
        signed = Set(checks.map(\.field))
        cached = checks
    }

    var fields: Set<String> {
        lock.withLock { signed }
    }

    var checks: [SignatureCheck] {
        let (latest, cached) = lock.withLock { (latest, cached) }
        if let cached { return cached }
        guard let latest else { return [] }
        let checks = DigitalSignature.checks(in: latest)
        lock.withLock { self.cached = checks }
        return checks
    }

    func saved(_ fresh: Data, for document: PDFDocument) -> Data {
        let (base, signed) = lock.withLock { (base, signed) }
        let stamps = DigitalStamp.all(in: document)
        let skipped = signed.union(stamps.filter(\.failed).map(\.field))
        var out = base
            .flatMap { SignatureMerge.merged(fresh, onto: $0, dropping: { skipped.contains($0[DigitalSignature.tag]?.text ?? "") }) }
            ?? DigitalSignature.unstamped(fresh, fields: skipped)
        var applied: Set<String> = []
        for stamp in stamps where !skipped.contains(stamp.field) {
            do {
                out = try DigitalSignature.sign(out, field: stamp.field, identity: stamp.identity, date: stamp.date)
                applied.insert(stamp.field)
            } catch {
                stamp.failed = true
                out = DigitalSignature.unstamped(out, fields: [stamp.field])
                Task { @MainActor in NSApp.presentError(error) }
            }
        }
        lock.withLock {
            guard self.base != nil || !applied.isEmpty else { return }
            latest = out
            cached = nil
            if !applied.isEmpty {
                self.base = out
                self.signed.formUnion(applied)
            }
        }
        return out
    }
}
