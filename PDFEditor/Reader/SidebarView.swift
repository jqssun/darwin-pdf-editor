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
    @Environment(\.displayScale) private var scale
    @State private var cache = DrawingCache()

    var body: some View {
        let drawing = cache.drawing(for: editor, generation: model.documentGeneration)
        ScrollViewReader { proxy in
            List(0 ..< editor.doc.pageCount, id: \.self, selection: _selection) { index in
                VStack(spacing: 4) {
                    if let page = editor.doc.page(at: index), let image = _thumbnail(page, drawing) {
                        Image(decorative: image, scale: scale)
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
            .onChange(of: model.currentPage, initial: true) { proxy.scrollTo($1) }
        }
    }

    private var _selection: Binding<Int?> {
        Binding { model.currentPage } set: { if let page = $0 { model.reveal(page: page) } }
    }

    private func _thumbnail(_ page: Page, _ drawing: PageDrawing) -> CGImage? {
        let size = page.displaySize
        return drawing.image(page, scale: min(160 / max(size.width, 1), 200 / max(size.height, 1)) * scale)
    }
}

@MainActor
private final class DrawingCache {
    private var held: (generation: Int, drawing: PageDrawing)?

    func drawing(for editor: DocumentEditor, generation: Int) -> PageDrawing {
        if let held, held.generation == generation, held.drawing.doc === editor.doc { return held.drawing }
        let drawing = PageDrawing(editor: editor)
        held = (generation, drawing)
        return drawing
    }
}

private struct OutlineList: View {
    @ObservedObject var model: ReaderModel
    let editor: DocumentEditor
    @State private var selection: Outline.ID?

    var body: some View {
        let roots = Outline.items(in: editor.doc)
        if roots.isEmpty {
            Text("No Outline")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(roots, children: \.branches, selection: $selection) { Text($0.title) }
                .listStyle(.sidebar)
                .onChange(of: selection) { _, id in
                    let item = roots.flatMap(\.flattened).first { $0.id == id }
                    if let page = item?.page(in: editor.doc) { model.reveal(page: page) }
                }
        }
    }
}

private struct AnnotationList: View {
    @ObservedObject var model: ReaderModel
    @ObservedObject var editor: DocumentEditor
    @State private var selection: Annot?

    var body: some View {
        let groups = editor.doc.pages.enumerated().compactMap { index, page -> (Int, [Annot])? in
            let annots = page.annots.filter(\.isEditable)
            return annots.isEmpty ? nil : (index, annots)
        }
        if groups.isEmpty {
            Text("No Annotations")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(selection: $selection) {
                ForEach(groups, id: \.0) { index, annots in
                    Section("Page \(index + 1)") {
                        ForEach(annots, id: \.self) { annot in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(ToolKind(annot)?.name ?? annot.subtype)
                                if let contents = annot.contents, !contents.isEmpty {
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
            .onChange(of: selection) { if let page = $1?.page?.index { model.reveal(page: page) } }
        }
    }
}

private extension Outline {
    var branches: [Outline]? {
        children.isEmpty ? nil : children
    }
}
