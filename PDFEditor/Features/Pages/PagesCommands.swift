import Foundation

enum LabelCommand: CaseIterable {
    case cover
    case arabic
    case roman

    static let context: [LabelCommand] = [.arabic, .roman, .cover]

    var title: String {
        switch self {
        case .cover: String(localized: "Label as Cover")
        case .arabic: String(localized: "Label This Page Forward as 1,2,3,4,…")
        case .roman: String(localized: "Label This Page Forward as i, ii, iii, iv,…")
        }
    }

    @MainActor
    static func nodes(at page: Int, editor: DocumentEditor) -> [MenuNode] {
        context.map { command in .action(command.title) { command.apply(at: page, editor: editor) } }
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

@MainActor
enum PagesMenu {
    static var nodes: [MenuNode] {
        PagesTool.allCases.map { .command($0.title, #selector(ReaderController.pagesTool(_:)), tag: $0.tag) }
            + [
                .divider,
                .command(String(localized: "Page Resize…"), #selector(ReaderController.pageResize(_:))),
                HeaderFooterMenu.feed,
                .submenu(
                    String(localized: "Page Labels"),
                    LabelCommand.allCases.map { .command($0.title, #selector(ReaderController.labelPages(_:)), tag: $0.tag) }
                )
            ]
    }
}

extension ReaderController {
    @objc func pagesTool(_ sender: Any?) {
        model.editor?.session(PagesSession.self).select(PagesTool(tag: MenuSender.tag(of: sender)))
    }

    @objc func pageResize(_ sender: Any?) {
        if let editor = model.editor { PageResize.present(editor, current: model.currentPage) }
    }

    @objc func labelPages(_ sender: Any?) {
        guard let editor = model.editor, let page = model.pageTools?.target else { return }
        LabelCommand(tag: MenuSender.tag(of: sender)).apply(at: page, editor: editor)
    }
}
