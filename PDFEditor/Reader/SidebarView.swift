import Combine
import SwiftUI

enum SidebarTab: String, CaseIterable, Identifiable {
    case thumbnails
    case outline
    case annotations
    case bookmarks

    static let key = "PDFEditor.reader.sidebarTab"

    var id: Self {
        self
    }

    var title: String {
        switch self {
        case .thumbnails: String(localized: "Thumbnails")
        case .outline: String(localized: "Table of Contents")
        case .annotations: String(localized: "Highlights and Notes")
        case .bookmarks: String(localized: "Bookmarks")
        }
    }
}

struct SidebarView: View {
    @ObservedObject var model: ReaderModel
    #if os(iOS)
    @State private var editing = EditMode.inactive
    #endif

    var body: some View {
        VStack(spacing: 0) {
            Picker("Panel", selection: $model.sidebarTab) {
                ForEach(SidebarTab.allCases) { tab in
                    Text(tab.title).tag(tab)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            #if os(iOS)
            .selecting($editing, shown: model.sidebarTab == .annotations || model.sidebarTab == .bookmarks)
            #endif
            .padding(8)
            if let editor = model.editor {
                switch model.sidebarTab {
                case .outline: OutlineList(model: model, editor: editor)
                case .annotations: AnnotationList(model: model, editor: editor)
                case .thumbnails: ThumbnailList(model: model, editor: editor)
                case .bookmarks: BookmarkList(model: model, editor: editor)
                }
            } else {
                Spacer()
            }
        }
        #if os(iOS)
        .environment(\.editMode, $editing)
        .onChange(of: model.sidebarTab) { _ in editing = .inactive }
        #endif
    }
}

private struct ThumbnailList: View {
    @ObservedObject var model: ReaderModel
    @ObservedObject var editor: DocumentEditor
    @StateObject private var feed = ThumbnailFeed()
    @Environment(\.displayScale) private var scale

    var body: some View {
        let labels = editor.doc.labels
        ScrollViewReader { proxy in
            List(0 ..< editor.doc.pageCount, id: \.self, selection: _selection) { index in
                PageThumbnail(index: index, label: labels?[index] ?? "\(index + 1)", size: ThumbnailFeed.size(index, in: model), feed: feed)
                    .frame(maxWidth: .infinity)
                    .padding(4)
                    .tapSelects { model.go(to: index) }
                    .rowMenu { MenuNodes(nodes: LabelCommand.nodes(at: index, editor: editor)) }
            }
            .listStyle(.sidebar)
            #if os(macOS)
            .contextMenu(forSelectionType: Int.self) { picked in
                if let page = picked.min() { MenuNodes(nodes: LabelCommand.nodes(at: page, editor: editor)) }
            }
            #endif
            .task(id: model.currentPage) { proxy.scrollTo(model.currentPage) }
        }
        .task(id: model.documentGeneration) { feed.attach(model, scale: scale) }
        .onChange(of: scale) { feed.attach(model, scale: $0) }
    }

    private var _selection: Binding<Int?> {
        Binding { model.currentPage } set: { if let page = $0 { model.go(to: page) } }
    }
}

private struct PageThumbnail: View {
    let index: Int
    let label: String
    let size: CGSize
    let feed: ThumbnailFeed
    @State private var image: CGImage?
    @Environment(\.displayScale) private var scale

    var body: some View {
        VStack(spacing: 4) {
            Color.white
                .aspectRatio(size, contentMode: .fit)
                .overlay {
                    if let image {
                        Image(decorative: image, scale: scale)
                            .resizable()
                    }
                }
                .frame(maxHeight: 200)
                .border(Color.separator)
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .onAppear { image = feed.show(index) }
        .onDisappear {
            feed.hide(index)
            image = nil
        }
        .onReceive(feed.updates(index)) { image = feed.image(index) }
    }
}

@MainActor
final class ThumbnailFeed: ObservableObject {
    private static let box = CGSize(width: 160, height: 200)
    private static let lanes = min(4, ProcessInfo.processInfo.activeProcessorCount)

    let delivered = PassthroughSubject<Int, Never>()
    private let token = DeliveryToken()
    private var store: RenderStore?
    private var shown: Set<Int> = []
    private var scheduler: ViewportScheduler?
    private var scale: CGFloat?
    private weak var model: ReaderModel?
    private var changes: AnyCancellable?

    init() {
        token.target = { [weak self] key, _ in
            if case let .thumbnail(index) = key { self?.delivered.send(index) }
        }
    }

    func attach(_ model: ReaderModel, scale: CGFloat) {
        guard let file = model.file else { return }
        if self.scale.map({ $0 != scale }) == true { model.sheet.thumbnails.removeAll { _ in true } }
        self.model = model
        self.scale = scale
        store = model.sheet
        scheduler?.cancelAll()
        scheduler = ViewportScheduler(renderer: file.lanes(Self.lanes), cache: model.sheet)
        changes = model.editor?.pageChanged.sink { [weak self] index in
            guard let self, shown.contains(index) else { return }
            delivered.send(index)
        }
        _request()
        shown.forEach(delivered.send)
    }

    func show(_ index: Int) -> CGImage? {
        shown.insert(index)
        _request()
        return image(index)
    }

    func hide(_ index: Int) {
        shown.remove(index)
        _request()
    }

    func updates(_ index: Int) -> AnyPublisher<Void, Never> {
        delivered.filter { $0 == index }.map { _ in }.eraseToAnyPublisher()
    }

    static func size(_ index: Int, in model: ReaderModel) -> CGSize {
        model.pageSizes.indices.contains(index) ? model.pageSizes[index] : box
    }

    func image(_ index: Int) -> CGImage? {
        guard let content = store?.image(for: .thumbnail(page: index)) else { return nil }
        guard let editor = model?.editor, let page = editor.doc.page(at: index), page.annots.contains(where: \.isVisible),
              let context = CGContext.paper(width: content.width, height: content.height) else { return content }
        let size = page.displaySize
        context.draw(content, in: CGRect(x: 0, y: 0, width: content.width, height: content.height))
        context.scaleBy(x: CGFloat(content.width) / size.width, y: CGFloat(content.height) / size.height)
        PageDrawing.annotate(page, with: editor.renderer, in: context)
        return context.makeImage() ?? content
    }

    private func _request() {
        guard let model, let scheduler, let store, let scale else { return }
        let sizes = model.pageSizes
        let jobs = shown.sorted().filter { sizes.indices.contains($0) && store.image(for: .thumbnail(page: $0)) == nil }.map {
            RenderJob(request: .thumbnail(page: $0, size: sizes[$0], box: Self.box, scale: scale), priority: .thumbnail)
        }
        let token = token
        scheduler.note(jobs) { token.deliver($0, duration: $1) }
    }
}

private struct OutlineList: View {
    @ObservedObject var model: ReaderModel
    let editor: DocumentEditor
    @State private var selection: Outline.ID?

    var body: some View {
        let roots = Outline.items(in: editor.doc)
        List(roots, children: \.branches, selection: $selection) { item in
            Text(item.title)
                .tapSelects { selection = item.id }
        }
        .listStyle(.sidebar)
        .onChange(of: selection) { id in
            let item = roots.flatMap(\.flattened).first { $0.id == id }
            if let page = item?.page(in: editor.doc) { model.go(to: page) }
        }
    }
}

private struct AnnotationList: View {
    @ObservedObject var model: ReaderModel
    @ObservedObject var editor: DocumentEditor

    var body: some View {
        let annots = editor.doc.pages.flatMap { $0.annots.filter(PointerTool.selectable) }
        ScrollViewReader { proxy in
            let selection = _selection(annots)
            List(annots, id: \.self, selection: selection) { annot in
                AnnotationRow(annot: annot, editor: editor)
                    .tapSelects { selection.wrappedValue = [annot] }
                    .rowMenu {
                        let picked = selection.wrappedValue.targets(annot)
                        MenuNodes(nodes: ContextMenu.annotations(annots.filter(picked.contains), editor: editor))
                    }
            }
            .listStyle(.sidebar)
            #if os(macOS)
            .contextMenu(forSelectionType: Annot.self) { picked in
                MenuNodes(nodes: ContextMenu.annotations(annots.filter(picked.contains), editor: editor))
            }
            .onDeleteCommand { editor.pointer.delete(editor: editor) }
            #endif
            .task(id: editor.pointer.selection) { if let first = editor.pointer.selection.first { proxy.scrollTo(first) } }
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
            if let added { model.go(to: index, rects: [added.rect], flash: true) }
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
                .fill((annot.stroke ?? annot.fill).map { Color(cgColor: $0.cg) } ?? .clear)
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
    @State private var picked: Set<Int> = []

    var body: some View {
        let marks = editor.doc.bookmarks
        let chosen = IndexSet(picked.filter(marks.contains))
        let allowed = editor.doc.canBookmark
        let selection = _selection(marks)
        List(selection: selection) {
            Section("Bookmarks") {
                ForEach(Array(marks), id: \.self) { index in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Page \(editor.doc.label(at: index) ?? String(index + 1))")
                            .font(.subheadline)
                            .bold()
                            .foregroundStyle(.secondary)
                        Text(editor.summary(page: index))
                            .font(.body)
                            .lineLimit(3)
                    }
                    .padding(.vertical, 2)
                    .tapSelects { selection.wrappedValue = [index] }
                    .contextMenu {
                        Button("Delete") { _delete(_menuTargets(index, chosen)) }
                            .disabled(!allowed)
                    }
                    .swipeActions {
                        Button(role: .destructive) { _delete([index]) } label: { Label("Delete", systemImage: "trash.fill") }
                            .disabled(!allowed)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        #if os(macOS)
        .onDeleteCommand(perform: chosen.isEmpty || !allowed ? nil : { _delete(chosen) })
        #endif
    }

    private func _menuTargets(_ index: Int, _ chosen: IndexSet) -> IndexSet {
        #if os(iOS)
        chosen.targets(index)
        #else
        [index]
        #endif
    }

    private func _delete(_ gone: IndexSet) {
        editor.setBookmarks(editor.doc.bookmarks.subtracting(gone), name: String(localized: "Delete"))
        picked.subtract(gone)
    }

    private func _selection(_ marks: IndexSet) -> Binding<Set<Int>> {
        Binding { picked } set: { next in
            if let added = marks.first(where: { next.contains($0) && !picked.contains($0) }) { model.go(to: added) }
            picked = next
        }
    }
}

private extension View {
    @ViewBuilder
    func rowMenu(@ViewBuilder _ menu: () -> some View) -> some View {
        #if os(iOS)
        contextMenu { menu() }
        #else
        self
        #endif
    }

    #if os(iOS)
    func selecting(_ mode: Binding<EditMode>, shown: Bool) -> some View {
        HStack {
            self
            Spacer()
            if shown {
                let title: LocalizedStringKey = mode.wrappedValue.isEditing ? "Done" : "Select"
                Button(title) { withAnimation { mode.wrappedValue = mode.wrappedValue.isEditing ? .inactive : .active } }
            }
        }
    }
    #endif
}

private extension SetAlgebra {
    func targets(_ item: Element) -> Self {
        contains(item) ? self : Self([item])
    }
}

private extension Outline {
    var branches: [Outline]? {
        children.isEmpty ? nil : children
    }
}
