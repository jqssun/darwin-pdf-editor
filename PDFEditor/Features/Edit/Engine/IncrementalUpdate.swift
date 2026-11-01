import Foundation

extension PDFFileReader {
    var nextNumber: Int {
        max(trailer["Size"]?.int ?? 0, (objects.keys.max() ?? 0) + 1)
    }

    func appending(_ changes: [(Int, PDFValue)], to data: Data) -> Data {
        guard !changes.isEmpty, let previous = Self._startxref(data), previous < data.count else { return data }
        var out = data
        if out.last != 0x0A { out.append(0x0A) }
        var offsets: [(Int, Int)] = []
        for (num, value) in changes {
            offsets.append((num, out.count))
            out.append(contentsOf: Array("\(num) 0 obj\n".utf8))
            let stored = trailer["Encrypt"] == .ref(num, 0) ? value : security?.encrypted(value, num: num, gen: 0) ?? value
            stored.write(to: &out)
            out.append(contentsOf: Array("\nendobj\n".utf8))
        }
        let start = out.count
        var tail = trailer.filter { ["Root", "Info", "ID", "Encrypt"].contains($0.key) }
        let size = max(nextNumber, (changes.map(\.0).max() ?? 0) + 1)
        tail["Prev"] = .int(previous)
        // coregraphics can't read classic xref sections chained to xref streams
        if !data[previous...].starts(with: Data("xref".utf8)) {
            offsets.append((size, start))
            offsets.sort { $0.0 < $1.0 }
            var rows = Data()
            for (_, offset) in offsets {
                rows.append(contentsOf: [
                    1,
                    UInt8(offset >> 24 & 0xFF),
                    UInt8(offset >> 16 & 0xFF),
                    UInt8(offset >> 8 & 0xFF),
                    UInt8(offset & 0xFF),
                    0
                ])
            }
            tail["Type"] = .name("XRef")
            tail["Size"] = .int(size + 1)
            tail["W"] = .array([.int(1), .int(4), .int(1)])
            tail["Index"] = .array(offsets.flatMap { [PDFValue.int($0.0), .int(1)] })
            out.append(contentsOf: Array("\(size) 0 obj\n".utf8))
            PDFValue.stream(tail, rows).write(to: &out)
            out.append(contentsOf: Array("\nendobj\nstartxref\n\(start)\n%%EOF\n".utf8))
            return out
        }
        var table = "xref\n"
        for (num, offset) in offsets {
            table += "\(num) 1\n" + String(format: "%010d 00000 n \n", offset)
        }
        out.append(contentsOf: Array(table.utf8))
        tail["Size"] = .int(size)
        out.append(contentsOf: Array("trailer\n".utf8))
        PDFValue.dict(tail).write(to: &out)
        out.append(contentsOf: Array("\nstartxref\n\(start)\n%%EOF\n".utf8))
        return out
    }

    private static func _startxref(_ data: Data) -> Int? {
        guard let range = data.range(of: Data("startxref".utf8), options: .backwards) else { return nil }
        var lexer = PDFLexer([UInt8](data[range.upperBound...]))
        return (try? lexer.value())?.int
    }
}
