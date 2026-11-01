import PDFKit
import SwiftUI

enum SidebarTab: CaseIterable, Identifiable {
    case outline
    case annotations
    case thumbnails

    var id: Self {
        self
    }

    var title: LocalizedStringKey {
        switch self {
        case .outline: "Outline"
        case .annotations: "Annotations"
        case .thumbnails: "Thumbnails"
        }
    }
}

struct SidebarView: View {
    @ObservedObject var model: ReaderModel
    @State private var tab = SidebarTab.thumbnails

    var body: some View {
        VStack(spacing: 0) {
            Picker("Panel", selection: $tab) {
                ForEach(SidebarTab.allCases) { tab in
                    Text(tab.title).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(8)
            if !model.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                SearchResults(model: model)
            } else if let editor = model.editor {
                switch tab {
                case .outline: OutlineList(model: model, editor: editor)
                case .annotations: AnnotationList(model: model, editor: editor)
                case .thumbnails: ThumbnailList(model: model, editor: editor)
                }
            } else {
                Spacer()
            }
        }
    }
}

private struct SearchResults: View {
    @ObservedObject var model: ReaderModel

    var body: some View {
        List {
            if model.hits.isEmpty {
                if model.isIndexing {
                    Text("Indexing…").foregroundStyle(.secondary)
                } else if model.indexReady {
                    Text("No matches").foregroundStyle(.secondary)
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
        .listStyle(.sidebar)
    }
}

private struct ThumbnailList: View {
    @ObservedObject var model: ReaderModel
    @ObservedObject var editor: DocumentEditor

    var body: some View {
        List(0 ..< editor.document.pageCount, id: \.self) { index in
            Button {
                model.reveal(page: index)
            } label: {
                VStack(spacing: 4) {
                    if let page = editor.document.page(at: index) {
                        Image(nsImage: page.thumbnail(of: CGSize(width: 160, height: 200), for: .cropBox))
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: 200)
                            .border(Color(nsColor: .separatorColor))
                    }
                    Text("\(index + 1)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(4)
                .background(index == model.currentPage ? Color.accentColor.opacity(0.2) : .clear, in: .rect(cornerRadius: 6))
            }
            .buttonStyle(.plain)
        }
        .listStyle(.sidebar)
    }
}

private struct OutlineItem: Identifiable {
    let id: Int
    let label: String
    let page: Int?
    let children: [OutlineItem]?
}

private struct OutlineList: View {
    @ObservedObject var model: ReaderModel
    let editor: DocumentEditor

    var body: some View {
        let items = _items(editor.document.outlineRoot)
        if items.isEmpty {
            Text("No Outline")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(items, children: \.children) { item in
                Button(item.label) {
                    if let page = item.page { model.reveal(page: page) }
                }
                .buttonStyle(.plain)
            }
            .listStyle(.sidebar)
        }
    }

    private func _items(_ outline: PDFOutline?) -> [OutlineItem] {
        var counter = 0
        func build(_ node: PDFOutline) -> [OutlineItem] {
            (0 ..< node.numberOfChildren).compactMap { index in
                guard let child = node.child(at: index) else { return nil }
                counter += 1
                let children = build(child)
                return OutlineItem(
                    id: counter,
                    label: child.label ?? "",
                    page: child.destination?.page.map { editor.document.index(for: $0) },
                    children: children.isEmpty ? nil : children
                )
            }
        }
        return outline.map(build) ?? []
    }
}

private struct AnnotationList: View {
    @ObservedObject var model: ReaderModel
    @ObservedObject var editor: DocumentEditor

    var body: some View {
        let groups = (0 ..< editor.document.pageCount).compactMap { index -> (Int, [PDFAnnotation])? in
            let annotations = editor.document.page(at: index)?.annotations.filter(\.isListed) ?? []
            return annotations.isEmpty ? nil : (index, annotations)
        }
        if groups.isEmpty {
            Text("No Annotations")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                ForEach(groups, id: \.0) { index, annotations in
                    Section("Page \(index + 1)") {
                        ForEach(annotations.indices, id: \.self) { position in
                            Button {
                                model.reveal(page: index)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(annotations[position].type ?? "")
                                    if let contents = annotations[position].contents, !contents.isEmpty {
                                        Text(contents)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .listStyle(.sidebar)
        }
    }
}

private extension PDFAnnotation {
    var isListed: Bool {
        !["Popup", "Link", "Widget"].contains(type ?? "")
    }
}
