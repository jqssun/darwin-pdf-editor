import SwiftUI

enum SidebarTab: CaseIterable, Identifiable {
    case outline
    case annotations
    case thumbnails
    case bookmarks

    var id: Self {
        self
    }

    var title: LocalizedStringKey {
        switch self {
        case .outline: "Outline"
        case .annotations: "Annotations"
        case .thumbnails: "Thumbnails"
        case .bookmarks: "Bookmarks"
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
            .pickerStyle(.menu)
            .labelsHidden()
            .padding(8)
            if let editor = model.editor {
                switch tab {
                case .outline: OutlineList(model: model, editor: editor)
                case .annotations: AnnotationList(model: model, editor: editor)
                case .thumbnails: ThumbnailList(model: model, editor: editor)
                case .bookmarks: BookmarkList(model: model, editor: editor)
                }
            } else {
                Spacer()
            }
        }
    }
}

struct ViewModeMenu: View {
    @ObservedObject var model: ReaderModel

    var body: some View {
        Toggle("Contact Sheet", isOn: Binding { model.contactSheet } set: { _ in model.toggleContactSheet() })
            .keyboardShortcut("6", modifiers: [.command, .option])
        Divider()
        ForEach(Array(PageDisplay.allCases.enumerated()), id: \.element) { offset, display in
            Toggle(display.title, isOn: Binding { model.display == display } set: { _ in model.display = display })
                .keyboardShortcut(KeyEquivalent(Character(String(offset + 1))), modifiers: .command)
        }
    }
}

private struct ThumbnailList: View {
    @ObservedObject var model: ReaderModel
    @ObservedObject var editor: DocumentEditor
    @State private var cache = DrawingCache()

    var body: some View {
        let drawing = cache.drawing(for: editor, generation: model.documentGeneration)
        ScrollViewReader { proxy in
            List(0 ..< editor.doc.pageCount, id: \.self, selection: _selection) { index in
                PageThumbnail(index: index, drawing: drawing)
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
}

struct ContactSheet: View {
    @ObservedObject var model: ReaderModel
    @ObservedObject var editor: DocumentEditor
    @State private var cache = DrawingCache()
    @FocusState private var focused: Bool

    var body: some View {
        let drawing = cache.drawing(for: editor, generation: model.documentGeneration)
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 180))]) {
                    ForEach(0 ..< editor.doc.pageCount, id: \.self) { index in
                        PageThumbnail(index: index, drawing: drawing)
                            .padding(8)
                            .background {
                                if index == model.currentPage { RoundedRectangle(cornerRadius: 8).fill(.selection) }
                            }
                            .contentShape(.rect)
                            .onTapGesture(count: 2) { model.openPage(index) }
                            .simultaneousGesture(TapGesture().onEnded { model.noteVisiblePage(index) })
                    }
                }
                .padding()
            }
            .focusable()
            .focusEffectDisabled()
            .focused($focused)
            .onKeyPress(.return) {
                model.openPage(model.currentPage)
                return .handled
            }
            .onAppear {
                proxy.scrollTo(model.currentPage, anchor: .center)
                focused = true
            }
        }
    }
}

private struct PageThumbnail: View {
    let index: Int
    let drawing: PageDrawing
    @Environment(\.displayScale) private var scale

    var body: some View {
        VStack(spacing: 4) {
            if let page = drawing.doc.page(at: index), let image = _image(page) {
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
    }

    private func _image(_ page: Page) -> CGImage? {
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
            EmptyList(title: "No Outline")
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

    var body: some View {
        let annots = editor.doc.pages.flatMap { $0.annots.filter(PointerTool.selectable) }
        if annots.isEmpty {
            EmptyList(title: "No Annotations")
        } else {
            ScrollViewReader { proxy in
                List(annots, id: \.self, selection: _selection(annots)) { AnnotationRow(annot: $0, editor: editor) }
                    .listStyle(.sidebar)
                    .contextMenu(forSelectionType: Annot.self) { picked in
                        MenuNodes(nodes: ContextMenu.annotations(annots.filter(picked.contains), editor: editor))
                    }
                    .onDeleteCommand { editor.pointer.delete(editor: editor) }
                    .onChange(of: editor.pointer.selection, initial: true) { if let first = $1.first { proxy.scrollTo(first) } }
            }
        }
    }

    private func _selection(_ annots: [Annot]) -> Binding<Set<Annot>> {
        let pointer = editor.pointer
        return Binding { Set(pointer.selection) } set: { picked in
            let added = annots.first { picked.contains($0) && !pointer.selection.contains($0) }
            guard let target = added ?? annots.first(where: picked.contains), let page = target.page, let index = page.index else {
                return pointer.deselect(editor: editor)
            }
            editor.select(page.annots.filter(picked.contains))
            if let added { model.reveal(page: index, rect: added.rect) }
        }
    }
}

private struct AnnotationRow: View {
    let annot: Annot
    let editor: DocumentEditor

    var body: some View {
        let kind = ToolKind(annot)
        HStack(alignment: .top, spacing: 6) {
            Capsule()
                .fill((annot.stroke ?? annot.fill).map { Color(nsColor: $0.ns) } ?? .clear)
                .frame(width: 3)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(MeasureKind(annot)?.name ?? kind?.name ?? annot.subtype)
                        .fontWeight(.semibold)
                    Spacer()
                    if let index = annot.page?.index {
                        Text("Page \(index + 1)")
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.caption)
                if kind?.markup != nil, let marked = editor.markedText(annot) {
                    Text(marked)
                        .lineLimit(4)
                }
                if let note = annot.contents, !note.isEmpty {
                    Text(note)
                        .lineLimit(4)
                        .foregroundStyle(.secondary)
                }
                HStack(alignment: .firstTextBaseline) {
                    if let author = annot.author {
                        Text(author)
                    }
                    Spacer()
                    if let date = annot.modified ?? annot.created {
                        Text(date, format: Date.FormatStyle(date: .abbreviated, time: .shortened))
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

private struct BookmarkList: View {
    @ObservedObject var model: ReaderModel
    @ObservedObject var editor: DocumentEditor

    var body: some View {
        let marks = editor.doc.bookmarks
        if marks.isEmpty {
            EmptyList(title: "No Bookmarks")
        } else {
            List(marks, id: \.self, selection: _selection(marks)) { index in
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(index + 1)")
                        .font(.subheadline)
                        .bold()
                    Text(editor.summary(page: index))
                }
                .padding(.vertical, 2)
                .swipeActions {
                    Button("Delete", systemImage: "trash.fill", role: .destructive) { editor.bookmark([index], false) }
                }
            }
            .listStyle(.sidebar)
            .contextMenu(forSelectionType: Int.self) { picked in
                Button("Delete", role: .destructive) { editor.bookmark(Array(picked), false) }
            }
            .onDeleteCommand { editor.bookmark([model.currentPage], false) }
        }
    }

    private func _selection(_ marks: [Int]) -> Binding<Int?> {
        Binding { marks.contains(model.currentPage) ? model.currentPage : nil } set: { if let page = $0 { model.reveal(page: page) } }
    }
}

private extension Outline {
    var branches: [Outline]? {
        children.isEmpty ? nil : children
    }
}

private struct EmptyList: View {
    let title: LocalizedStringKey

    var body: some View {
        Text(title)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
