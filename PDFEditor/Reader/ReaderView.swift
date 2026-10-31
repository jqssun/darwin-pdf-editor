import SwiftUI

struct ReaderView: View {
    @ObservedObject var model: ReaderModel

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 200, ideal: 240)
        } detail: {
            VStack(spacing: 0) {
                if model.file == nil {
                    empty
                } else {
                    DocumentScrollRepresentable(model: model)
                }
                status
            }
        }
        .toolbar { toolbar }
        .alert(
            "Can't Open PDF",
            isPresented: Binding(
                get: { model.lastError != nil },
                set: { if !$0 { model.lastError = nil } }
            )
        ) {
            Button("OK") { model.lastError = nil }
        } message: {
            Text(model.lastError ?? "")
        }
        .onChange(of: model.query) { _, newValue in
            if newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                model.runSearch()
            }
        }
    }

    private var sidebar: some View {
        List {
            if model.file != nil {
                Section(model.fileName) {
                    LabeledContent("Pages", value: "\(model.pageCount)")
                }
            }
            if !model.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Section("Results") {
                    if model.hits.isEmpty {
                        if model.isIndexing {
                            Text("Indexing…")
                                .foregroundStyle(.secondary)
                        } else if model.indexReady {
                            Text("No matches")
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        ForEach(model.hits) { hit in
                            Button {
                                model.reveal(page: hit.page)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Page \(hit.page + 1)")
                                    Text(hit.snippet)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar)
    }

    private var empty: some View {
        VStack(spacing: 12) {
            Image(systemName: "doc.richtext")
                .font(.system(size: 42, weight: .light))
                .foregroundStyle(.secondary)
            Text("Open a PDF")
                .font(.title2)
            Button("Open…") { model.openPanel() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var status: some View {
        Text(model.statusLine)
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.bar)
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem {
            Button {
                model.openPanel()
            } label: {
                Label("Open", systemImage: "folder")
            }
        }
        ToolbarItemGroup {
            Button {
                model.zoomOut()
            } label: {
                Image(systemName: "minus.magnifyingglass")
            }
            .help("Zoom Out")
            Text(percent)
                .monospacedDigit()
                .frame(width: 48)
            Button {
                model.zoomIn()
            } label: {
                Image(systemName: "plus.magnifyingglass")
            }
            .help("Zoom In")
            Button("Fit Width") { model.fitWidth() }
        }
        ToolbarItem {
            TextField("Find", text: $model.query)
                .textFieldStyle(.roundedBorder)
                .frame(width: 200)
                .onSubmit { model.runSearch() }
        }
    }

    private var percent: String {
        "\(Int((model.zoom * 100).rounded()))%"
    }
}
