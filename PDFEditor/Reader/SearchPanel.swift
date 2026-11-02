import SwiftUI

/// right panel with search results
struct SearchPanel: View {
    @ObservedObject var model: ReaderModel
    @State private var selection: SearchHit?

    var body: some View {
        List(selection: $selection) {
            if model.hits.isEmpty {
                if model.isIndexing {
                    Text("Indexing…").foregroundStyle(.secondary)
                } else if model.indexReady {
                    Text("No matches").foregroundStyle(.secondary)
                }
            } else {
                ForEach(model.hits, id: \.self) { hit in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Page \(hit.page + 1)")
                        Text(hit.snippet)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .onChange(of: selection) { if let page = $1?.page { model.reveal(page: page) } }
    }
}
