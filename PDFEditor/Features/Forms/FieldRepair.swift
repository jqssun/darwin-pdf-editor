import CoreGraphics
import Foundation

enum FieldRepair {
    private static let pushButton = 1 << 16
    private static let combo = 1 << 17

    static func repaired(_ data: Data, source: Data?, password: String = "") -> Data {
        guard data.range(of: Data("/AcroForm".utf8)) != nil, let reader = try? PDFFileReader(data: data),
              reader.acroForm["Fields"] != nil else { return data }
        var graft: (writer: PDFFileWriter, source: PDFFileReader)?
        var states: [(name: String, rect: CGRect, appearance: PDFValue)] = []
        func original(_ num: Int, _ rect: CGRect) -> PDFValue? {
            if graft == nil, let opened = source.flatMap({ try? PDFFileReader(data: $0, password: password) }) {
                graft = (PDFFileWriter(first: reader.nextNumber), opened)
                states = _stateWidgets(opened)
            }
            let name = _name(num, reader)
            guard let state = states.first(where: { $0.name == name && _same($0.rect, rect) }),
                  let source = graft?.source else { return nil }
            return graft?.writer.copy(state.appearance, from: source)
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
                      let rect = reader.resolve(widget["Rect"]).rect, let appearance = original(num, rect) else { continue }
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
            let kids = reader.resolve(current(field)["Kids"]).array?.compactMap(\.ref) ?? [field]
            let on = kids.lazy.compactMap { current($0)["AS"]?.name }.first { $0 != FormField.off }
            var fixed = current(field)
            fixed["V"] = .name(on ?? FormField.off)
            if fixed != current(field) { changes[field] = fixed }
        }
        let updates = changes.sorted { $0.key < $1.key }.map { ($0.key, PDFValue.dict($0.value)) }
        return reader.appending(updates + (graft?.writer.numbered ?? []), to: data)
    }

    private static func _widgets(_ reader: PDFFileReader) -> [Int] {
        reader.annotationRefs.map(\.annot).filter { reader.dict(.ref($0, 0))["Subtype"]?.name == "Widget" }
    }

    private static func _stateWidgets(_ reader: PDFFileReader) -> [(name: String, rect: CGRect, appearance: PDFValue)] {
        _widgets(reader).compactMap { num in
            let widget = reader.dict(.ref(num, 0))
            guard let appearance = widget["AP"], case .dict = reader.resolve(reader.dict(appearance)["N"]),
                  let rect = reader.resolve(widget["Rect"]).rect else { return nil }
            return (_name(num, reader), rect, appearance)
        }
    }

    private static func _field(_ num: Int, _ reader: PDFFileReader) -> Int? {
        var current = num
        for _ in 0 ..< 32 {
            let dict = reader.dict(.ref(current, 0))
            if dict["T"] != nil { return current }
            guard let parent = dict["Parent"]?.ref else { return nil }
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

    private static func _same(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 0.01 && abs(a.minY - b.minY) < 0.01 && abs(a.maxX - b.maxX) < 0.01 && abs(a.maxY - b.maxY) < 0.01
    }
}
