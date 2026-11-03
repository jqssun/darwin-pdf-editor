import Combine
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
    @StateObject private var feed = ThumbnailFeed()
    @Environment(\.displayScale) private var scale

    var body: some View {
        ScrollViewReader { proxy in
            List(0 ..< editor.doc.pageCount, id: \.self, selection: _selection) { index in
                PageThumbnail(index: index, size: ThumbnailFeed.size(index, in: model), feed: feed)
                    .frame(maxWidth: .infinity)
                    .padding(4)
            }
            .listStyle(.sidebar)
            .onChange(of: model.currentPage, initial: true) { proxy.scrollTo($1) }
        }
        .onChange(of: model.documentGeneration, initial: true) { feed.attach(model, scale: scale) }
        .onChange(of: scale) { feed.attach(model, scale: $1) }
    }

    private var _selection: Binding<Int?> {
        Binding { model.currentPage } set: { if let page = $0 { model.reveal(page: page) } }
    }
}

private struct PageThumbnail: View {
    let index: Int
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
                .border(Color(nsColor: .separatorColor))
            Text("\(index + 1)")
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

    let delivered = PassthroughSubject<Int, Never>()
    private let token = DeliveryToken()
    private let store = RenderStore(thumbnailBytes: 16 << 20, detailBytes: 0)
    private var shown: Set<Int> = []
    private var scheduler: ViewportScheduler?
    private var scale: CGFloat = 1
    private weak var model: ReaderModel?
    private var changes: AnyCancellable?

    init() {
        token.target = { [weak self] key, _ in
            if case let .thumbnail(index) = key { self?.delivered.send(index) }
        }
    }

    func attach(_ model: ReaderModel, scale: CGFloat) {
        guard let file = model.file else { return }
        self.model = model
        self.scale = scale
        scheduler?.cancelAll()
        store.thumbnails.removeAll { _ in true }
        scheduler = ViewportScheduler(renderer: file, cache: store)
        changes = model.editor?.pageChanged.sink { [weak self] index in
            guard let self, shown.contains(index) else { return }
            delivered.send(index)
        }
        _request()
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
        guard let content = store.image(for: .thumbnail(page: index)) else { return nil }
        guard let editor = model?.editor, let page = editor.doc.page(at: index), page.annots.contains(where: \.isVisible),
              let context = CGContext.paper(width: content.width, height: content.height) else { return content }
        let size = page.displaySize
        context.draw(content, in: CGRect(x: 0, y: 0, width: content.width, height: content.height))
        context.scaleBy(x: CGFloat(content.width) / size.width, y: CGFloat(content.height) / size.height)
        PageDrawing.annotate(page, with: editor.renderer, in: context)
        return context.makeImage() ?? content
    }

    private func _request() {
        guard let model, let scheduler else { return }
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
            if let added { model.reveal(page: index, rects: [added.rect], flash: true) }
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
