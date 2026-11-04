import AppKit
import SwiftUI

enum PagesTool: CaseIterable {
    case split

    var title: String {
        String(localized: "Split Pages")
    }

    var symbol: String {
        "rectangle.split.2x1"
    }
}

@MainActor
final class PagesSession: ObservableObject, EditorSession {
    static let mode = EditorMode.pages

    unowned let editor: DocumentEditor
    let splitter: SplitTool
    @Published private(set) var job: PageJob<CGFloat?>?
    @Published var notice: String?
    private var marks = PageCache<Set<HeaderFooter.Mark>>()

    init(editor: DocumentEditor) {
        self.editor = editor
        splitter = SplitTool(cuts: PageAnalysis(ContentDetector.splitCut) { [weak editor] page in
            guard let editor, let index = page.index else { return }
            editor.redraw(page: index)
        })
    }

    func page(_ tool: PagesTool) -> PageTool? {
        splitter
    }

    func split(_ indices: [Int]) {
        let pages = indices.compactMap(editor.doc.page(at:))
        guard job == nil, !pages.isEmpty else { return }
        let known = pages.map { splitter.cuts.known($0) }
        PageJob.start(pages, lanes: 5) { position, _, page in
            known[position] ?? ContentDetector.splitCut(of: page)
        } show: { [weak self] in
            self?.job = $0
        } apply: { [weak self] in
            self?._split($0)
        }
    }

    func has(_ wanted: Set<HeaderFooter.Mark>) -> Bool {
        editor.doc.pages.contains { !_marks($0).isDisjoint(with: wanted) }
    }

    private func _marks(_ page: Page) -> Set<HeaderFooter.Mark> {
        if let known = marks[page] { return known }
        let found = HeaderFooter.marks(on: page)
        marks[page] = found
        return found
    }

    private func _split(_ results: PageJob<CGFloat?>.Results) {
        var failure: Error?
        editor.perform(PagesTool.split.title) {
            for (page, result) in results where page.index != nil {
                do {
                    if let cut = try result.get() { PageEdits.split(page, at: cut) }
                } catch {
                    failure = failure ?? error
                }
            }
        }
        if let failure {
            notice = failure.localizedDescription
        }
    }
}

struct PagesOptions: View {
    @ObservedObject var editor: DocumentEditor
    @ObservedObject var session: PagesSession
    @EnvironmentObject private var model: ReaderModel
    @State private var splitting = false

    var body: some View {
        if session.tool == .split {
            Button("Split…") { splitting = true }
                .help("Splits double-page scans in two separate pages.")
                .disabled(session.job != nil)
                .sheet(isPresented: $splitting) {
                    PageRangeSheet(title: PagesTool.split.title, count: editor.doc.pageCount, current: model.currentPage) {} apply: {
                        session.split($0)
                    }
                }
        }
    }
}
