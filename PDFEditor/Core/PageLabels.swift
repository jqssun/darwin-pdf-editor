import Foundation

struct PageLabel: Equatable {
    enum Style: String, CaseIterable {
        case decimal = "D"
        case upperRoman = "R"
        case lowerRoman = "r"
        case upperAlpha = "A"
        case lowerAlpha = "a"

        func format(_ number: Int) -> String {
            switch self {
            case .decimal: String(number)
            case .upperRoman: Self._roman(number)
            case .lowerRoman: Self._roman(number).lowercased()
            case .upperAlpha: Self._alpha(number)
            case .lowerAlpha: Self._alpha(number).lowercased()
            }
        }

        private static let _numerals: [(Int, String)] = [
            (1000, "M"), (900, "CM"), (500, "D"), (400, "CD"), (100, "C"), (90, "XC"),
            (50, "L"), (40, "XL"), (10, "X"), (9, "IX"), (5, "V"), (4, "IV"), (1, "I")
        ]

        private static let _repeats = 100

        private static func _roman(_ number: Int) -> String {
            var rest = number % 1000
            return _numerals.dropFirst().reduce(into: String(repeating: "M", count: min(max(number, 0) / 1000, _repeats))) { out, numeral in
                while rest >= numeral.0 {
                    out += numeral.1
                    rest -= numeral.0
                }
            }
        }

        private static func _alpha(_ number: Int) -> String {
            guard number > 0, let letter = UnicodeScalar(65 + (number - 1) % 26) else { return "" }
            return String(repeating: Character(letter), count: min((number - 1) / 26 + 1, _repeats))
        }
    }

    var style: Style?
    var prefix = ""
    var start = 1

    func text(at offset: Int) -> String {
        prefix + (style?.format(start + offset) ?? "")
    }
}

struct PageLabels {
    let revision: Int
    let count: Int
    let ranges: [Int: PageLabel]
    let texts: [String]?
}

extension Doc {
    var pageLabels: [Int: PageLabel] {
        get {
            _labeled.ranges
        }
        set {
            guard let root = store.root else { return }
            var ranges = newValue
            if !ranges.isEmpty, ranges[0] == nil { ranges[0] = PageLabel(style: .decimal) }
            let entries = ranges.map { key, label in
                var info: [String: PDFValue] = ["Type": .name("PageLabel")]
                if let style = label.style { info["S"] = .name(style.rawValue) }
                if !label.prefix.isEmpty { info["P"] = .text(label.prefix) }
                if label.start != 1 { info["St"] = .int(label.start) }
                return (key: key, value: PDFValue.dict(info))
            }
            store.update(root) { $0["PageLabels"] = entries.isEmpty ? nil : PDFTree<Int>.node(entries) }
        }
    }

    func label(at index: Int) -> String? {
        Self._label(at: index, in: pageLabels)
    }

    var labels: [String]? {
        _labeled.texts
    }

    func index(ofLabel text: String) -> Int? {
        labels?.firstIndex(of: text)
    }

    func shiftLabels(_ change: PageShift, total: Int) {
        let ranges = pageLabels
        let keys = ranges.keys.sorted()
        var kept: [Int: PageLabel] = [:]
        for (position, key) in keys.enumerated() {
            let end = position + 1 < keys.count ? keys[position + 1] : total
            guard var label = ranges[key], let first = (key ..< max(end, key + 1)).first(where: { change.map($0) != nil }),
                  let moved = change.map(first) else { continue }
            if label.style != nil { label.start += first - key }
            kept[key == 0 ? 0 : moved] = label
        }
        if kept != ranges { pageLabels = kept }
    }

    private var _labeled: PageLabels {
        if let labeled, labeled.revision == store.revision, labeled.count == pageCount { return labeled }
        let tree = PDFTree<Int>(store: store, root: store.lookup(store.root, "PageLabels"))
        let ranges = Dictionary(tree.all.map { entry in
            let info = store.dict(entry.value)
            let label = PageLabel(
                style: store.resolve(info["S"]).name.flatMap(PageLabel.Style.init(rawValue:)),
                prefix: store.resolve(info["P"]).text ?? "",
                start: max(store.resolve(info["St"]).int ?? 1, 1)
            )
            return (entry.key, label)
        }) { first, _ in first }
        let texts = ranges.isEmpty ? nil : (0 ..< pageCount).map { Self._label(at: $0, in: ranges) ?? String($0 + 1) }
        let fresh = PageLabels(revision: store.revision, count: pageCount, ranges: ranges, texts: texts)
        labeled = fresh
        return fresh
    }

    private static func _label(at index: Int, in ranges: [Int: PageLabel]) -> String? {
        guard let key = ranges.keys.filter({ $0 <= index }).max(), let label = ranges[key] else { return nil }
        return label.text(at: index - key)
    }
}
