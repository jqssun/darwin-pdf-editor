import Foundation

final class PDFStore: PDFObjects {
    struct Diff {
        fileprivate var values: [Int: PDFValue?] = [:]
        fileprivate var trailer: [String: PDFValue]?
        fileprivate var rewrite: Bool?

        var isEmpty: Bool {
            values.isEmpty && trailer == nil && rewrite == nil
        }

        var touched: Set<Int> {
            Set(values.keys)
        }

        func previous(_ num: Int, in store: PDFStore) -> PDFValue? {
            guard let index = values.index(forKey: num) else { return store.object(num) }
            return values[index].value ?? store.reader?.object(num)
        }
    }

    private(set) var reader: PDFFileReader?
    private(set) var trailer: [String: PDFValue]
    private(set) var edits: [Int: PDFValue] = [:]
    private(set) var revision = 0
    var rewrite = false {
        willSet {
            if let last = logs.indices.last, logs[last].rewrite == nil { logs[last].rewrite = rewrite }
        }
    }

    var version: String?
    private var next: Int
    private var logs: [Diff] = []

    init(reader: PDFFileReader?) {
        self.reader = reader
        trailer = reader?.trailer ?? [:]
        next = max(reader?.size ?? 1, 1)
    }

    convenience init(data: Data, password: String = "") throws {
        try self.init(reader: PDFFileReader(data: data, password: password))
    }

    static func blank() -> PDFStore {
        let store = PDFStore(reader: nil)
        let pages = store.add(.dict(["Type": .name("Pages"), "Kids": .array([]), "Count": .int(0)]))
        store.setTrailer("Root", store.add(.dict(["Type": .name("Catalog"), "Pages": pages])))
        return store
    }

    var root: PDFValue? {
        trailer["Root"]
    }

    func rebase(_ saved: PDFFileReader) {
        reader = saved
        edits = [:]
        trailer = saved.trailer
        next = max(next, saved.size)
        rewrite = false
        revision += 1
    }

    var catalog: [String: PDFValue] {
        dict(root)
    }

    func object(_ num: Int) -> PDFValue? {
        if let value = edits[num] { return value }
        return reader?.object(num)
    }

    func generation(_ num: Int) -> Int {
        num < (reader?.size ?? 0) ? reader?.generation(num) ?? 0 : 0
    }

    func ref(_ num: Int) -> PDFValue {
        .ref(num, generation(num))
    }

    func set(_ num: Int, _ value: PDFValue) {
        _note(num)
        edits[num] = value
        revision += 1
    }

    @discardableResult
    func add(_ value: PDFValue) -> PDFValue {
        let num = next
        next += 1
        set(num, value)
        return .ref(num, 0)
    }

    func update(_ ref: PDFValue, _ change: (inout [String: PDFValue]) -> Void) {
        guard let num = ref.ref else { return }
        switch object(num) {
        case var .dict(entries)?:
            change(&entries)
            set(num, .dict(entries))
        case .stream(var entries, let data)?:
            change(&entries)
            set(num, .stream(entries, data))
        default:
            break
        }
    }

    func setTrailer(_ key: String, _ value: PDFValue?) {
        if let last = logs.indices.last, logs[last].trailer == nil { logs[last].trailer = trailer }
        trailer[key] = value
        revision += 1
    }

    func begin() {
        logs.append(Diff())
    }

    func end() -> Diff {
        let log = logs.removeLast()
        if let last = logs.indices.last {
            logs[last].values.merge(log.values) { outer, _ in outer }
            if logs[last].trailer == nil { logs[last].trailer = log.trailer }
            if logs[last].rewrite == nil { logs[last].rewrite = log.rewrite }
        }
        return log
    }

    var isRecording: Bool {
        !logs.isEmpty
    }

    var touched: Set<Int> {
        logs.first.map { Set($0.values.keys) } ?? []
    }

    func original(_ num: Int) -> PDFValue? {
        if let saved = logs.first?.values[num] { return saved ?? reader?.object(num) }
        return object(num)
    }

    func record(_ body: () throws -> Void) rethrows -> Diff {
        begin()
        do {
            try body()
        } catch {
            let log = logs.removeLast()
            for (num, value) in log.values {
                edits[num] = value
            }
            if let saved = log.trailer { trailer = saved }
            if let saved = log.rewrite { _rewrite(saved) }
            throw error
        }
        return end()
    }

    @discardableResult
    func apply(_ diff: Diff) -> Diff {
        var inverse = Diff()
        for (num, value) in diff.values {
            _note(num)
            inverse.values[num] = .some(edits[num])
            edits[num] = value
        }
        if let saved = diff.trailer {
            if let last = logs.indices.last, logs[last].trailer == nil { logs[last].trailer = trailer }
            inverse.trailer = trailer
            trailer = saved
        }
        if let saved = diff.rewrite {
            inverse.rewrite = rewrite
            rewrite = saved
        }
        revision += 1
        return inverse
    }

    private func _rewrite(_ value: Bool) {
        let open = logs
        logs = []
        rewrite = value
        logs = open
    }

    private func _note(_ num: Int) {
        guard let last = logs.indices.last, logs[last].values.index(forKey: num) == nil else { return }
        logs[last].values[num] = .some(edits[num])
    }

    func copy(
        _ value: PDFValue,
        from source: PDFObjects,
        map: inout [Int: Int],
        skip: Set<String> = [],
        stop: Set<Int> = []
    ) -> PDFValue {
        switch value {
        case let .ref(num, _):
            if let mapped = map[num] { return .ref(mapped, 0) }
            guard !stop.contains(num) else { return .null }
            let ref = add(.null)
            let mapped = ref.ref ?? 0
            map[num] = mapped
            set(mapped, copy(source.object(num) ?? .null, from: source, map: &map, skip: skip, stop: stop))
            return ref
        case let .array(items):
            return .array(items.map { copy($0, from: source, map: &map, skip: skip, stop: stop) })
        case let .dict(entries):
            return .dict(_copy(entries, from: source, map: &map, skip: skip, stop: stop))
        case let .stream(entries, data):
            return .stream(_copy(entries, from: source, map: &map, skip: skip, stop: stop), data)
        default:
            return value
        }
    }

    func copy(_ value: PDFValue, from source: PDFObjects, skip: Set<String> = []) -> PDFValue {
        var map: [Int: Int] = [:]
        return copy(value, from: source, map: &map, skip: skip)
    }

    private func _copy(
        _ entries: [String: PDFValue],
        from source: PDFObjects,
        map: inout [Int: Int],
        skip: Set<String>,
        stop: Set<Int>
    ) -> [String: PDFValue] {
        var out: [String: PDFValue] = [:]
        for (key, item) in entries where !skip.contains(key) {
            out[key] = copy(item, from: source, map: &map, skip: skip, stop: stop)
        }
        return out
    }
}
