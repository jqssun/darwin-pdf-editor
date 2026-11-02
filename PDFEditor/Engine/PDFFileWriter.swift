import CoreGraphics
import Foundation

struct PDFFileWriter {
    private var objects: [PDFValue] = []
    private var copied: [ObjectIdentifier: (reader: PDFFileReader, map: [Int: Int])] = [:]
    private let first: Int

    /// first above 1 numbers objects for appending to existing file
    init(first: Int = 1) {
        self.first = first
    }

    var numbered: [(Int, PDFValue)] {
        objects.enumerated().map { (first + $0.offset, $0.element) }
    }

    mutating func add(_ value: PDFValue) -> PDFValue {
        objects.append(value)
        return .ref(first + objects.count - 1, 0)
    }

    mutating func set(_ ref: PDFValue, to value: PDFValue) {
        if let num = ref.ref { objects[num - first] = value }
    }

    mutating func copy(_ value: PDFValue, from reader: PDFFileReader) -> PDFValue {
        switch value {
        case let .ref(num, _):
            let key = ObjectIdentifier(reader)
            if let mapped = copied[key]?.map[num] { return .ref(mapped, 0) }
            let ref = add(.null)
            guard let mapped = ref.ref else { return .null }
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

    mutating func page(box: CGRect, resources: [String: PDFValue], content: Data) -> Data {
        let stream = add(.stream([:], content))
        let pages = add(.null)
        let page = add(.dict([
            "Type": .name("Page"), "Parent": pages, "Resources": .dict(resources), "Contents": stream,
            "MediaBox": .array([box.minX, box.minY, box.maxX, box.maxY].map { .real($0) })
        ]))
        set(pages, to: .dict(["Type": .name("Pages"), "Kids": .array([page]), "Count": .int(1)]))
        let root = add(.dict(["Type": .name("Catalog"), "Pages": pages]))
        return data(root: root)
    }

    func data(root: PDFValue, trailer: [String: PDFValue] = [:]) -> Data {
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
        PDFValue.dict(trailer.merging(["Size": .int(objects.count + 1), "Root": root]) { $1 }).write(to: &out)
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
