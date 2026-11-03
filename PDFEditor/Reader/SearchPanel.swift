import AppKit
import PDFKit
import SwiftUI

struct SearchPanel: View {
    @ObservedObject var model: ReaderModel
    @ObservedObject var search: DocumentSearch

    var body: some View {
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
                    ForEach(search.hits.indices, id: \.self) { index in
                        let hit = search.hits[index]
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Page \(hit.location.page + 1)")
                            Text(hit.snippet())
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
        .onChange(of: search.current) { _, index in
            guard let index, search.hits.indices.contains(index) else { return }
            let hit = search.hits[index]
            model.reveal(page: hit.location.page, rect: hit.pages.first.map(hit.bounds(for:)))
        }
    }
}

struct SearchField: NSViewRepresentable {
    @ObservedObject var model: ReaderModel

    func makeCoordinator() -> Coordinator {
        Coordinator(model: model)
    }

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = String(localized: "Search")
        field.target = context.coordinator
        field.action = #selector(Coordinator.search(_:))
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.model = model
        if field.stringValue != model.query { field.stringValue = model.query }
        guard context.coordinator.mode != model.searchMode else { return }
        context.coordinator.mode = model.searchMode
        field.searchMenuTemplate = context.coordinator.menu()
    }

    @MainActor
    final class Coordinator: NSObject {
        var model: ReaderModel
        var mode: SearchMode?

        init(model: ReaderModel) {
            self.model = model
        }

        func menu() -> NSMenu {
            let menu = NSMenu()
            for (tag, mode) in SearchMode.allCases.enumerated() {
                let item = NSMenuItem(title: mode.title, action: #selector(pick(_:)), keyEquivalent: "")
                item.target = self
                item.tag = tag
                item.state = mode == self.mode ? .on : .off
                menu.addItem(item)
            }
            return menu
        }

        @objc func search(_ sender: NSSearchField) {
            model.query = sender.stringValue
            model.runSearch()
        }

        @objc func pick(_ sender: NSMenuItem) {
            model.searchMode = SearchMode.allCases[sender.tag]
        }
    }
}
