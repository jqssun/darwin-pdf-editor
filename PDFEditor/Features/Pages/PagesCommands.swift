import Foundation

enum LabelCommand: CaseIterable {
    case arabic
    case roman
    case cover

    var title: String {
        switch self {
        case .cover: String(localized: "Label as Cover")
        case .arabic: String(localized: "Label This Page Forward as 1,2,3,4,…")
        case .roman: String(localized: "Label This Page Forward as i, ii, iii, iv,…")
        }
    }

    @MainActor
    static func nodes(at page: Int, editor: DocumentEditor) -> [MenuNode] {
        allCases.map { command in .action(command.title) { command.apply(at: page, editor: editor) } }
    }

    @MainActor
    func apply(at page: Int, editor: DocumentEditor) {
        let doc = editor.doc
        editor.perform("") { doc.pageLabels = labels(doc.pageLabels, at: page, count: doc.pageCount) }
    }

    func labels(_ ranges: [Int: PageLabel], at page: Int, count: Int) -> [Int: PageLabel] {
        var ranges = ranges.isEmpty ? [0: PageLabel(style: .decimal)] : ranges
        switch self {
        case .arabic, .roman:
            ranges = ranges.filter { $0.key < page }
            ranges[page] = PageLabel(style: self == .arabic ? .decimal : .lowerRoman)
        case .cover:
            let next = page + 1
            if next < count, ranges[next] == nil, let key = ranges.keys.filter({ $0 <= page }).max(), var label = ranges[key] {
                label.start += page - key
                ranges[next] = label
            }
            ranges[page] = PageLabel(prefix: String(localized: "Cover"))
        }
        return ranges
    }
}
