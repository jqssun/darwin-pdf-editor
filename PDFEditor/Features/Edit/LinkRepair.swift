import Foundation

enum LinkRepair {
    private static let marker = Data("/#2323".utf8)
    private static let fits: Set<String> = ["XYZ", "Fit", "FitH", "FitV", "FitR", "FitB", "FitBH", "FitBV"]

    static func repaired(_ data: Data) -> Data {
        guard data.range(of: marker) != nil, let reader = try? PDFFileReader(data: data),
              let previous = _startxref(data) else { return data }
        let pages = reader.pageRefs
        var fixed: [(Int, PDFValue)] = []
        for (num, value) in reader.objects.sorted(by: { $0.key < $1.key }) {
            if case .stream = value { continue }
            let repaired = _fix(value, pages: pages)
            if repaired != value { fixed.append((num, repaired)) }
        }
        guard !fixed.isEmpty else { return data }
        var out = data
        if out.last != 0x0A { out.append(0x0A) }
        var offsets: [(Int, Int)] = []
        for (num, value) in fixed {
            offsets.append((num, out.count))
            out.append(contentsOf: Array("\(num) 0 obj\n".utf8))
            value.write(to: &out)
            out.append(contentsOf: Array("\nendobj\n".utf8))
        }
        let start = out.count
        var table = "xref\n"
        for (num, offset) in offsets {
            table += "\(num) 1\n" + String(format: "%010d 00000 n \n", offset)
        }
        out.append(contentsOf: Array(table.utf8))
        var trailer = reader.trailer.filter { ["Root", "Info", "ID"].contains($0.key) }
        trailer["Size"] = .int(max(reader.trailer["Size"]?.int ?? 0, (reader.objects.keys.max() ?? 0) + 1))
        trailer["Prev"] = .int(previous)
        out.append(contentsOf: Array("trailer\n".utf8))
        PDFValue.dict(trailer).write(to: &out)
        out.append(contentsOf: Array("\nstartxref\n\(start)\n%%EOF\n".utf8))
        return out
    }

    private static func _fix(_ value: PDFValue, pages: [Int?]) -> PDFValue {
        switch value {
        case let .array(items):
            if items.count >= 2, let name = items[0].name, name.hasPrefix("#23"), let number = Int(name.dropFirst(3)),
               pages.indices.contains(number - 1), let page = pages[number - 1], let fit = items[1].name, fits.contains(fit)
            {
                let target = PDFValue.ref(page, 0)
                if fit == "XYZ", items.count == 2 { return .array([target, .name("FitB")]) }
                if fit == "XYZ", items.count == 4 { return .array([target] + items.dropFirst() + [.int(0)]) }
                return .array([target] + items.dropFirst())
            }
            return .array(items.map { _fix($0, pages: pages) })
        case let .dict(entries):
            return .dict(entries.mapValues { _fix($0, pages: pages) })
        default:
            return value
        }
    }

    private static func _startxref(_ data: Data) -> Int? {
        guard let range = data.range(of: Data("startxref".utf8), options: .backwards) else { return nil }
        var lexer = PDFLexer([UInt8](data[range.upperBound...]))
        return (try? lexer.value())?.int
    }
}
