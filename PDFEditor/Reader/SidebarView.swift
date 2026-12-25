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
        case .outline: String(localized: "Outline")
        case .annotations: String(localized: "Highlights and Notes")
        case .bookmarks: String(localized: "Bookmarks")
        }
    }
}

struct SidebarView: View {
    @ObservedObject var model: ReaderModel
    var opened: () -> Void = {}
    var close: (() -> Void)?

    var body: some View {
        let tab = model.sidebarTab
        _content
            .sidebarHeader(title: tab.title, selects: [.outline, .annotations, .bookmarks].contains(tab), close: close) { _picker }
            .sidebarEditing(reset: tab)
    }

    private var _picker: some View {
        Picker("Panel", selection: $model.sidebarTab) {
            ForEach(SidebarTab.allCases) { tab in
                Text(tab.title).tag(tab)
            }
        }
        .labelsHidden()
    }

    @ViewBuilder private var _content: some View {
        if let editor = model.editor {
            switch model.sidebarTab {
            case .outline: OutlineList(model: model, editor: editor, opened: opened)
            case .annotations: AnnotationList(model: model, editor: editor, opened: opened)
            case .thumbnails: ThumbnailList(model: model, editor: editor, opened: opened)
            case .bookmarks: BookmarkList(model: model, editor: editor, opened: opened)
            }
        } else {
            Spacer()
        }
    }
}

private struct ThumbnailList: View {
    @ObservedObject var model: ReaderModel
    @ObservedObject var editor: DocumentEditor
    let opened: () -> Void
    @StateObject private var feed = ThumbnailFeed()
    @Environment(\.displayScale) private var scale

    var body: some View {
        let labels = editor.doc.labels
        ScrollViewReader { proxy in
            List(0 ..< editor.doc.pageCount, id: \.self, selection: _selection) { index in
                PageThumbnail(index: index, label: labels?[index] ?? "\(index + 1)", size: ThumbnailFeed.size(index, in: model), feed: feed)
                    .frame(maxWidth: .infinity)
                    .padding(4)
                    .listRowSeparator(.hidden)
                    .tapSelects { _selection.wrappedValue = index }
                    .rowMenu(index, in: [], _menu)
            }
            .listStyle(.sidebar)
            .selectionMenu(Int.self, _menu)
            .task(id: model.currentPage) { proxy.scrollTo(model.currentPage) }
        }
        .task(id: model.documentGeneration) { feed.attach(model, scale: scale) }
        .onChange(of: scale) { feed.attach(model, scale: $0) }
    }

    private var _selection: Binding<Int?> {
        Binding { model.currentPage } set: {
            if let page = $0 {
                model.go(to: page)
                opened()
            }
        }
    }

    private func _menu(_ picked: Set<Int>) -> MenuNodes {
        MenuNodes(nodes: picked.min().map { LabelCommand.nodes(at: $0, editor: editor) } ?? [])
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
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Page \(label)"))
        .accessibilityAddTraits(.isButton)
    }
}

@MainActor
final class ThumbnailFeed: ObservableObject {
    private static let box = CGSize(width: 160, height: 200)
    private static let lanes = min(4, ProcessInfo.processInfo.activeProcessorCount)

    let delivered = PassthroughSubject<Int, Never>()
    private let token = DeliveryToken()
    private let annotated = RenderCache(budget: 16 << 20)
    private var store: RenderStore?
    private var shown: Set<Int> = []
    private var ahead: Set<Int> = []
    private var scheduler: ViewportScheduler?
    private var scale: CGFloat?
    private weak var model: ReaderModel?
    private var changes: Set<AnyCancellable> = []
    #if os(iOS)
    private var annotating: [Int: Offload] = [:]
    #endif

    init() {
        token.target = { [weak self] key, _ in
            if case let .thumbnail(index) = key { self?._deliver(index) }
        }
    }

    func attach(_ model: ReaderModel, scale: CGFloat) {
        guard let file = model.file else { return }
        if self.scale.map({ $0 != scale }) == true { model.sheet.thumbnails.removeAll { _ in true } }
        self.model = model
        self.scale = scale
        store = model.sheet
        ahead = []
        annotated.removeAll { _ in true }
        #if os(iOS)
        annotating.values.forEach { $0.cancel() }
        annotating = [:]
        #endif
        scheduler?.cancelAll()
        scheduler = ViewportScheduler(renderer: file.lanes(Self.lanes), cache: model.sheet)
        changes = []
        model.editor?.pageChanged.sink { [weak self] in self?._changed($0) }.store(in: &changes)
        model.relieved.sink { [weak self] in self?.annotated.removeAll { _ in true } }.store(in: &changes)
        _request()
        shown.forEach(_deliver)
    }

    func show(_ index: Int) -> CGImage? {
        shown.insert(index)
        ahead.remove(index)
        _request()
        return image(index)
    }

    func hide(_ index: Int) {
        shown.remove(index)
        _request()
    }

    func prefetch(_ indices: [Int]) {
        ahead.formUnion(indices)
        _request()
    }

    func cancel(_ indices: [Int]) {
        ahead.subtract(indices)
        _request()
    }

    func updates(_ index: Int) -> AnyPublisher<Void, Never> {
        delivered.filter { $0 == index }.map { _ in }.eraseToAnyPublisher()
    }

    static func size(_ index: Int, in model: ReaderModel) -> CGSize {
        model.pageSizes.indices.contains(index) ? model.pageSizes[index] : box
    }

    func image(_ index: Int) -> CGImage? {
        let key = RenderKey.thumbnail(page: index)
        guard let content = store?.image(for: key) else { return nil }
        if let image = annotated.image(for: key) { return image }
        guard let job = _job(index, content) else { return content }
        #if os(iOS)
        if job.isPortable { return _annotate(index, job, again: false) }
        #endif
        guard let image = job.render() else { return content }
        annotated.insert(image, for: key)
        return image
    }

    private func _job(_ index: Int, _ content: CGImage) -> _Annotating? {
        guard let editor = model?.editor, let page = editor.doc.page(at: index), page.annots.contains(where: \.isVisible)
        else { return nil }
        return _Annotating(content: content, page: page, renderer: editor.renderer)
    }

    private func _deliver(_ index: Int) {
        #if os(iOS)
        guard image(index) != nil else { return }
        #endif
        delivered.send(index)
    }

    private func _changed(_ index: Int) {
        #if os(iOS)
        if shown.contains(index), let content = store?.image(for: .thumbnail(page: index)), let job = _job(index, content), job.isPortable {
            _ = _annotate(index, job, again: true)
            return
        }
        annotating[index]?.cancel()
        #endif
        annotated.removeAll { $0.page == index }
        if shown.contains(index) { delivered.send(index) }
    }

    #if os(iOS)
    private func _annotate(_ index: Int, _ job: _Annotating, again: Bool) -> CGImage? {
        let work = annotating[index] ?? Offload()
        annotating[index] = work
        guard again || !work.isBusy else { return nil }
        work.run({ job.render()?.prepared() }) { [weak self] in self?._annotated(index, $0 ?? job.content) }
        return nil
    }

    private func _annotated(_ index: Int, _ image: CGImage) {
        let key = RenderKey.thumbnail(page: index)
        annotated.removeAll { $0 == key }
        annotated.insert(image, for: key)
        delivered.send(index)
    }
    #endif

    private func _request() {
        guard let model, let scheduler, let store, let scale else { return }
        let sizes = model.pageSizes
        let wanted = shown.sorted() + ahead.sorted()
        let jobs = wanted.filter { sizes.indices.contains($0) && store.image(for: .thumbnail(page: $0)) == nil }.map {
            RenderJob(request: .thumbnail(page: $0, size: sizes[$0], box: Self.box, scale: scale), priority: .thumbnail)
        }
        let token = token
        scheduler.note(jobs) { token.deliver($0, duration: $1) }
    }
}

// sent off main only when portable
private struct _Annotating: @unchecked Sendable {
    let content: CGImage
    let size: CGSize
    let transform: CGAffineTransform
    let crop: CGRect
    let layers: [(blend: BlendMode, paint: Paint)]

    @MainActor
    init(content: CGImage, page: Page, renderer: AppearanceRenderer) {
        self.content = content
        size = page.displaySize
        transform = page.transform
        crop = page.cropBox
        layers = PageDrawing.layers(page, with: renderer, printing: false)
    }

    var isPortable: Bool {
        layers.allSatisfy(\.paint.isPortable)
    }

    func render() -> CGImage? {
        guard let context = CGContext.paper(width: content.width, height: content.height) else { return nil }
        context.draw(content, in: CGRect(x: 0, y: 0, width: content.width, height: content.height))
        context.scaleBy(x: CGFloat(content.width) / size.width, y: CGFloat(content.height) / size.height)
        PageDrawing.paint(transform, crop: crop, in: context) { PageDrawing.draw(layers, in: context) }
        return context.makeImage()
    }
}

private struct AnnotationList: View {
    @ObservedObject var model: ReaderModel
    @ObservedObject var editor: DocumentEditor
    let opened: () -> Void
    @Environment(\.listEditing) private var editing

    var body: some View {
        let annots = editor.doc.pages.flatMap { $0.annots.filter(PointerTool.selectable) }
        ScrollViewReader { proxy in
            let selection = _selection(annots)
            let menu = { (picked: Set<Annot>) in
                MenuNodes(nodes: ContextMenu.annotations(annots.filter(picked.contains), editor: editor))
            }
            List(annots, id: \.self, selection: selection) { annot in
                AnnotationRow(annot: annot, editor: editor)
                    .tapSelects { selection.wrappedValue = [annot] }
                    .rowMenu(annot, in: selection.wrappedValue, menu)
            }
            .listStyle(.sidebar)
            .selectionMenu(Annot.self, menu)
            .deleteCommand { editor.pointer.delete(editor: editor) }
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
            if editor.mode == .forms { editor.choose(.annotations) }
            editor.select(page.annots.filter(picked.contains))
            if let added {
                model.go(to: index, rects: [added.rect], flash: true)
                if !editing { opened() }
            }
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
    let opened: () -> Void
    @State private var picked: Set<Int> = []
    @Environment(\.listEditing) private var editing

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
                        Button("Delete") { _delete(chosen.menuTargets(index)) }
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
        .deleteCommand(chosen.isEmpty || !allowed ? nil : { _delete(chosen) })
    }

    private func _delete(_ gone: IndexSet) {
        editor.setBookmarks(editor.doc.bookmarks.subtracting(gone), name: String(localized: "Delete"))
        picked.subtract(gone)
    }

    private func _selection(_ marks: IndexSet) -> Binding<Set<Int>> {
        Binding { picked } set: { next in
            if let added = marks.first(where: { next.contains($0) && !picked.contains($0) }) {
                model.go(to: added)
                if !editing { opened() }
            }
            picked = next
        }
    }
}

extension EnvironmentValues {
    var listEditing: Bool {
        #if os(iOS)
        editMode?.wrappedValue.isEditing == true
        #else
        false
        #endif
    }
}
