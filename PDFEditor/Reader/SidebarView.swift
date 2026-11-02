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
            if let editor = model.editor {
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

private struct ThumbnailList: View {
    @ObservedObject var model: ReaderModel
    @ObservedObject var editor: DocumentEditor

    var body: some View {
        ScrollViewReader { proxy in
            List(0 ..< editor.document.pageCount, id: \.self, selection: _selection) { index in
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
            }
            .listStyle(.sidebar)
            // list loses selection on rows it hasn't loaded so keep current page in view
            .onChange(of: model.currentPage, initial: true) { proxy.scrollTo($1) }
        }
    }

    /// getter tracks scrolling and setter only runs on user picks
    private var _selection: Binding<Int?> {
        Binding { model.currentPage } set: { if let page = $0 { model.reveal(page: page) } }
    }
}

private struct OutlineList: View {
    @ObservedObject var model: ReaderModel
    let editor: DocumentEditor
    @State private var selection: PDFOutline?

    var body: some View {
        let roots = editor.document.outlineRoot?.children ?? []
        if roots.isEmpty {
            Text("No Outline")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(roots, id: \.self, children: \.branches, selection: $selection) { Text($0.label ?? "") }
                .listStyle(.sidebar)
                .onChange(of: selection) { model.reveal($1?.target) }
        }
    }
}

private struct AnnotationList: View {
    @ObservedObject var model: ReaderModel
    @ObservedObject var editor: DocumentEditor
    @State private var selection: PDFAnnotation?

    var body: some View {
        let groups = (0 ..< editor.document.pageCount).compactMap { index -> (Int, [PDFAnnotation])? in
            let annotations = editor.document.page(at: index)?.annotations.filter(\.isEditable) ?? []
            return annotations.isEmpty ? nil : (index, annotations)
        }
        if groups.isEmpty {
            Text("No Annotations")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(selection: $selection) {
                ForEach(groups, id: \.0) { index, annotations in
                    Section("Page \(index + 1)") {
                        ForEach(annotations, id: \.self) { annotation in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(ToolKind(annotation)?.name ?? annotation.type ?? "")
                                if let contents = annotation.contents, !contents.isEmpty {
                                    Text(contents)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                            }
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .onChange(of: selection) { model.reveal($1?.page) }
        }
    }
}

private extension ReaderModel {
    func reveal(_ page: PDFPage?) {
        if let page, let editor { reveal(page: editor.document.index(for: page)) }
    }
}

private extension PDFOutline {
    /// nil on leaves so list shows no disclosure
    var branches: [PDFOutline]? {
        numberOfChildren == 0 ? nil : children
    }
}
