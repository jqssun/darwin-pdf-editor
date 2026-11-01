import Foundation

struct PDFFileWriter {
    private(set) var objects: [PDFValue] = []
    private var copied: [ObjectIdentifier: (reader: PDFFileReader, map: [Int: Int])] = [:]

    mutating func add(_ value: PDFValue) -> PDFValue {
        objects.append(value)
        return .ref(objects.count, 0)
    }

    mutating func set(_ ref: PDFValue, to value: PDFValue) {
        if case let .ref(num, _) = ref { objects[num - 1] = value }
    }

    mutating func copy(_ value: PDFValue, from reader: PDFFileReader) -> PDFValue {
        switch value {
        case let .ref(num, _):
            let key = ObjectIdentifier(reader)
            if let mapped = copied[key]?.map[num] { return .ref(mapped, 0) }
            let ref = add(.null)
            guard case let .ref(mapped, _) = ref else { return .null }
            copied[key, default: (reader, [:])].map[num] = mapped
            set(ref, to: copy(reader.objects[num] ?? .null, from: reader))
            return ref
        case let .array(items):
            return .array(items.map { copy($0, from: reader) })
        case let .dict(entries):
            return .dict(_copy(entries, from: reader))
        case let .stream(entries, data):
            return .stream(_copy(entries, from: reader), data)
        default:
            return value
        }
    }

    func data(root: PDFValue) -> Data {
        var out = Data("%PDF-1.7\n%".utf8)
        out.append(contentsOf: [0xE2, 0xE3, 0xCF, 0xD3, 0x0A])
        var offsets: [Int] = []
        for (index, object) in objects.enumerated() {
            offsets.append(out.count)
            out.append(contentsOf: Array("\(index + 1) 0 obj\n".utf8))
            object.write(to: &out)
            out.append(contentsOf: Array("\nendobj\n".utf8))
        }
        let start = out.count
        var table = "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for offset in offsets {
            table += String(format: "%010d 00000 n \n", offset)
        }
        out.append(contentsOf: Array(table.utf8))
        out.append(contentsOf: Array("trailer\n".utf8))
        PDFValue.dict(["Size": .int(objects.count + 1), "Root": root]).write(to: &out)
        out.append(contentsOf: Array("\nstartxref\n\(start)\n%%EOF\n".utf8))
        return out
    }

    private mutating func _copy(_ entries: [String: PDFValue], from reader: PDFFileReader) -> [String: PDFValue] {
        var out: [String: PDFValue] = [:]
        for (key, item) in entries where key != "Parent" && key != "P" {
            out[key] = copy(item, from: reader)
        }
        return out
    }
}
