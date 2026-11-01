import CoreGraphics
import Foundation

enum FieldRepair {
    private static let pushButton = 1 << 16
    private static let combo = 1 << 17

    static func repaired(_ data: Data, source: Data?, password: String = "") -> Data {
        guard data.range(of: Data("/AcroForm".utf8)) != nil, let reader = try? PDFFileReader(data: data),
              reader.dict(reader.dict(reader.trailer["Root"])["AcroForm"])["Fields"] != nil else { return data }
        var graft: _Graft?
        var states: [(name: String, rect: CGRect, appearance: PDFValue)] = []
        func original(_ num: Int, _ rect: CGRect) -> PDFValue? {
            if graft == nil, let opened = source.flatMap({ try? PDFFileReader(data: $0, password: password) }) {
                graft = _Graft(reader: opened, next: reader.nextNumber)
                states = _stateWidgets(opened)
            }
            let name = _name(num, reader)
            return states.first { $0.name == name && _same($0.rect, rect) }.flatMap { graft?.value($0.appearance) }
        }
        var changes: [Int: [String: PDFValue]] = [:]
        var buttons = Set<Int>()
        func current(_ num: Int) -> [String: PDFValue] {
            changes[num] ?? reader.dict(.ref(num, 0))
        }
        for num in _widgets(reader) {
            let widget = reader.dict(.ref(num, 0))
            guard let field = _field(num, reader) else { continue }
            let flags = _inherited("Ff", from: num, reader).int ?? 0
            switch _inherited("FT", from: num, reader).name {
            case "Btn" where flags & pushButton == 0:
                guard case .stream = reader.resolve(reader.dict(widget["AP"])["N"]),
                      let rect = _rect(reader.resolve(widget["Rect"]).numbers), let appearance = original(num, rect) else { continue }
                var fixed = current(num)
                fixed["AP"] = appearance
                if field != num { fixed["V"] = nil }
                changes[num] = fixed
                buttons.insert(field)
            case "Ch" where flags & combo == 0:
                guard let indices = reader.resolve(widget["I"] ?? current(field)["I"]).array?.compactMap(\.int) else { continue }
                let options = reader.resolve(_inherited("Opt", from: num, reader)).array ?? []
                let exports = indices.filter(options.indices.contains).map { options[$0] }
                    .map { reader.resolve($0).array.map { reader.resolve($0.first) } ?? reader.resolve($0) }
                var fixed = current(field)
                fixed["V"] = exports.count > 1 ? .array(exports) : exports.first
                fixed["I"] = .array(indices.map(PDFValue.int))
                if fixed != current(field) { changes[field] = fixed }
                if field != num, current(num)["V"] != nil || current(num)["I"] != nil {
                    changes[num] = current(num).filter { $0.key != "V" && $0.key != "I" }
                }
            default:
                continue
            }
        }
        for field in buttons {
            let kids = reader.resolve(current(field)["Kids"]).array?.compactMap { kid -> Int? in
                if case let .ref(num, _) = kid { num } else { nil }
            } ?? [field]
            let on = kids.lazy.compactMap { current($0)["AS"]?.name }.first { $0 != FormField.off }
            var fixed = current(field)
            fixed["V"] = .name(on ?? FormField.off)
            if fixed != current(field) { changes[field] = fixed }
        }
        let updates = changes.sorted { $0.key < $1.key }.map { ($0.key, PDFValue.dict($0.value)) }
        return reader.appending(updates + (graft?.objects ?? []), to: data)
    }

    private static func _widgets(_ reader: PDFFileReader) -> [Int] {
        reader.pages.flatMap { page in
            (reader.resolve(page["Annots"]).array ?? []).compactMap { annot -> Int? in
                guard case let .ref(num, _) = annot, reader.dict(annot)["Subtype"]?.name == "Widget" else { return nil }
                return num
            }
        }
    }

    private static func _stateWidgets(_ reader: PDFFileReader) -> [(name: String, rect: CGRect, appearance: PDFValue)] {
        _widgets(reader).compactMap { num in
            let widget = reader.dict(.ref(num, 0))
            guard let appearance = widget["AP"], case .dict = reader.resolve(reader.dict(appearance)["N"]),
                  let rect = _rect(reader.resolve(widget["Rect"]).numbers) else { return nil }
            return (_name(num, reader), rect, appearance)
        }
    }

    private static func _field(_ num: Int, _ reader: PDFFileReader) -> Int? {
        var current = num
        for _ in 0 ..< 32 {
            let dict = reader.dict(.ref(current, 0))
            if dict["T"] != nil { return current }
            guard case let .ref(parent, _)? = dict["Parent"] else { return nil }
            current = parent
        }
        return nil
    }

    private static func _inherited(_ key: String, from num: Int, _ reader: PDFFileReader) -> PDFValue {
        var dict = reader.dict(.ref(num, 0))
        for _ in 0 ..< 32 {
            if let value = dict[key] { return reader.resolve(value) }
            guard let parent = dict["Parent"] else { break }
            dict = reader.dict(parent)
        }
        return .null
    }

    private static func _name(_ num: Int, _ reader: PDFFileReader) -> String {
        var parts: [String] = []
        var dict = reader.dict(.ref(num, 0))
        for _ in 0 ..< 32 {
            if let part = reader.resolve(dict["T"]).text { parts.insert(part, at: 0) }
            guard let parent = dict["Parent"] else { break }
            dict = reader.dict(parent)
        }
        return parts.joined(separator: ".")
    }

    private static func _rect(_ numbers: [Double]?) -> CGRect? {
        guard let numbers, numbers.count == 4 else { return nil }
        return CGRect(x: numbers[0], y: numbers[1], width: numbers[2] - numbers[0], height: numbers[3] - numbers[1]).standardized
    }

    private static func _same(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 0.01 && abs(a.minY - b.minY) < 0.01 && abs(a.maxX - b.maxX) < 0.01 && abs(a.maxY - b.maxY) < 0.01
    }
}

/// copies objects of opened file under new numbers
private struct _Graft {
    let reader: PDFFileReader
    var next: Int
    private(set) var objects: [(Int, PDFValue)] = []
    private var numbers: [Int: Int] = [:]

    init(reader: PDFFileReader, next: Int) {
        self.reader = reader
        self.next = next
    }

    mutating func value(_ value: PDFValue) -> PDFValue {
        switch value {
        case let .ref(num, _):
            if let mapped = numbers[num] { return .ref(mapped, 0) }
            let mapped = next
            next += 1
            numbers[num] = mapped
            let copy = self.value(reader.objects[num] ?? .null)
            objects.append((mapped, copy))
            return .ref(mapped, 0)
        case let .array(items):
            return .array(items.map { self.value($0) })
        case let .dict(entries):
            return .dict(_entries(entries))
        case let .stream(entries, data):
            return .stream(_entries(entries), data)
        default:
            return value
        }
    }

    private mutating func _entries(_ entries: [String: PDFValue]) -> [String: PDFValue] {
        var out: [String: PDFValue] = [:]
        for (key, item) in entries where key != "Parent" && key != "P" {
            out[key] = value(item)
        }
        return out
    }
}
