import AppKit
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
                            .frame(maxWidth: .infinity)
                    } else if !model.searchMode.terms(model.query).isEmpty {
                        Text("No matches").foregroundStyle(.secondary)
                    }
                } else {
                    Section {
                        ForEach(Array(search.hits.enumerated()), id: \.offset) { _, hit in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Page \(hit.page + 1)")
                                Text(hit.snippet)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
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
            .command(String(localized: "Find…"), #selector(ReaderWindowController.showFind(_:)), key: "f"),
            .command(String(localized: "Find Next"), #selector(ReaderWindowController.findNext(_:)), key: "g"),
            .command(
                String(localized: "Find Previous"),
                #selector(ReaderWindowController.findPrevious(_:)),
                key: MenuKey("g", [.command, .shift])
            ),
            .command(String(localized: "Use Selection for Find"), #selector(ReaderWindowController.useSelectionForFind(_:)), key: "e"),
            .command(String(localized: "Jump to Selection"), #selector(ReaderWindowController.jumpToSelection(_:)), key: "j")
        ]
    }

    static var modes: [MenuNode] {
        SearchMode.allCases.map { .command($0.title, #selector(ReaderWindowController.searchMode(_:)), tag: $0.tag) }
    }
}

extension ReaderWindowController {
    @objc func showFind(_ sender: Any?) {
        model.find()
    }

    @objc func findNext(_ sender: Any?) {
        model.findNext()
    }

    @objc func findPrevious(_ sender: Any?) {
        model.findPrevious()
    }

    @objc func useSelectionForFind(_ sender: Any?) {
        model.useSelectionForFind()
    }

    @objc func jumpToSelection(_ sender: Any?) {
        model.jumpToSelection()
    }

    @objc func searchMode(_ sender: NSMenuItem) {
        model.searchMode = SearchMode(tag: sender.tag)
    }
}
