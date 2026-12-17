import SwiftUI

struct SearchPanel: View {
    @ObservedObject var model: ReaderModel
    @ObservedObject var search: DocumentSearch

    var body: some View {
        ScrollViewReader { proxy in
            List(selection: $search.current) {
                if search.hits.isEmpty {
                    if search.isSearching {
                        ProgressView()
                            .controlSize(.small)
                    } else if model.searchMode.terms(model.query).isEmpty {
                        Text("Enter text in search field").foregroundStyle(.secondary)
                    } else {
                        Text("No matches").foregroundStyle(.secondary)
                    }
                } else {
                    Section {
                        ForEach(Array(search.hits.enumerated()), id: \.offset) { index, hit in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Page \(hit.page + 1)")
                                Text(hit.snippet)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            .tapSelects { search.current = index }
                        }
                    } header: {
                        Text("\(search.hits.count) matches")
                    }
                }
            }
            .listStyle(.sidebar)
            .onChange(of: search.current) { if let index = $0 { proxy.scrollTo(index) } }
        }
    }
}

enum FindCommands {
    static var nodes: [MenuNode] {
        [
            .command(String(localized: "Find…"), #selector(ReaderController.showFind(_:)), key: "f"),
            .command(String(localized: "Find Next"), #selector(ReaderController.findNext(_:)), key: "g"),
            .command(
                String(localized: "Find Previous"),
                #selector(ReaderController.findPrevious(_:)),
                key: MenuKey("g", [.command, .shift])
            ),
            .command(String(localized: "Use Selection for Find"), #selector(ReaderController.useSelectionForFind(_:)), key: "e"),
            .command(String(localized: "Jump to Selection"), #selector(ReaderController.centerSelectionInVisibleArea(_:)), key: "j")
        ]
    }

    static var modes: [MenuNode] {
        SearchMode.allCases.map { .command($0.title, #selector(ReaderController.searchMode(_:)), tag: $0.tag) }
    }
}

extension ReaderController {
    @objc func showFind(_ sender: Any?) {
        model.find()
    }

    #if os(macOS)
    @objc func findNext(_ sender: Any?) {
        model.findNext()
    }

    @objc func findPrevious(_ sender: Any?) {
        model.findPrevious()
    }

    @objc func useSelectionForFind(_ sender: Any?) {
        model.useSelectionForFind()
    }

    override func centerSelectionInVisibleArea(_ sender: Any?) {
        model.jumpToSelection()
    }
    #else
    override func findNext(_ sender: Any?) {
        model.findNext()
    }

    override func findPrevious(_ sender: Any?) {
        model.findPrevious()
    }

    override func useSelectionForFind(_ sender: Any?) {
        model.useSelectionForFind()
    }

    @objc func centerSelectionInVisibleArea(_ sender: Any?) {
        model.jumpToSelection()
    }
    #endif

    @objc func searchMode(_ sender: Any?) {
        model.searchMode = SearchMode(tag: MenuSender.tag(of: sender))
    }
}
