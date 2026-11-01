import Foundation

enum LinkRepair {
    private static let marker = Data("/#2323".utf8)
    private static let fits: Set<String> = ["XYZ", "Fit", "FitH", "FitV", "FitR", "FitB", "FitBH", "FitBV"]

    static func repaired(_ data: Data) -> Data {
        guard data.range(of: marker) != nil, let reader = try? PDFFileReader(data: data) else { return data }
        let pages = reader.pageRefs
        let fixed = reader.objects.sorted { $0.key < $1.key }.compactMap { num, value -> (Int, PDFValue)? in
            if case .stream = value { return nil }
            let repaired = _fix(value, pages: pages)
            return repaired == value ? nil : (num, repaired)
        }
        return reader.appending(fixed, to: data)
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
}
