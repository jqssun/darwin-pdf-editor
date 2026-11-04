import AppKit
import Combine

@MainActor
final class ContactGrid: NSObject, NSCollectionViewDataSource, NSCollectionViewDelegate {
    let scroll = NSScrollView()
    private let grid = SheetView()
    private let feed = ThumbnailFeed()
    private var model: ReaderModel?
    private var generation: Int?
    private var labels: [String]?
    private var ready: AnyCancellable?

    override init() {
        super.init()
        let layout = NSCollectionViewFlowLayout()
        layout.itemSize = SheetItem.size
        layout.minimumInteritemSpacing = 8
        layout.minimumLineSpacing = 8
        layout.sectionInset = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        grid.collectionViewLayout = layout
        grid.isSelectable = true
        grid.allowsMultipleSelection = true
        grid.allowsEmptySelection = true
        grid.focusRingType = .none
        grid.backgroundColors = [.windowBackgroundColor]
        grid.register(SheetItem.self, forItemWithIdentifier: SheetItem.id)
        grid.dataSource = self
        grid.delegate = self
        grid.onOpen = { [weak self] in self?.model?.openPage($0) }
        grid.tools = { [weak self] in self?.model?.pageTools }
        grid.pageMenu = { [weak self] in self?._menu($0) }
        grid.onWindow = { [weak self] in self?._appear() }
        scroll.documentView = grid
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        ready = feed.delivered.sink { [weak self] in self?._refresh($0) }
    }

    func sync(_ model: ReaderModel) {
        self.model = model
        if generation != model.documentGeneration {
            generation = model.documentGeneration
            labels = model.editor?.doc.labels
            _attach()
            grid.reloadData()
        }
        let selected = Set(model.selection.map { IndexPath(item: $0, section: 0) })
        if grid.selectionIndexPaths != selected {
            grid.selectionIndexPaths = selected
            grid.scrollToItems(at: selected, scrollPosition: .nearestHorizontalEdge)
        }
    }

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        model?.pageCount ?? 0
    }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let item = collectionView.makeItem(withIdentifier: SheetItem.id, for: indexPath)
        if let item = item as? SheetItem, let model {
            item.show(labels?[indexPath.item] ?? (indexPath.item + 1).formatted(), size: ThumbnailFeed.size(indexPath.item, in: model))
        }
        return item
    }

    func collectionView(
        _ collectionView: NSCollectionView,
        willDisplay item: NSCollectionViewItem,
        forRepresentedObjectAt indexPath: IndexPath
    ) {
        (item as? SheetItem)?.image = feed.show(indexPath.item)
    }

    func collectionView(
        _ collectionView: NSCollectionView,
        didEndDisplaying item: NSCollectionViewItem,
        forRepresentedObjectAt indexPath: IndexPath
    ) {
        feed.hide(indexPath.item)
    }

    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        _note()
        if let index = indexPaths.map(\.item).min() { model?.noteVisiblePage(index) }
    }

    func collectionView(_ collectionView: NSCollectionView, didDeselectItemsAt indexPaths: Set<IndexPath>) {
        _note()
    }

    private func _note() {
        model?.selection = IndexSet(grid.selectionIndexPaths.map(\.item))
    }

    private func _attach() {
        guard let model, let window = grid.window else { return }
        feed.attach(model, scale: window.backingScaleFactor)
    }

    private func _appear() {
        _attach()
        grid.window?.makeFirstResponder(grid)
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?._reveal() }
        }
    }

    private func _reveal() {
        guard let model, model.currentPage < grid.numberOfItems(inSection: 0) else { return }
        grid.layoutSubtreeIfNeeded()
        grid.scrollToItems(
            at: [IndexPath(item: model.currentPage, section: 0)],
            scrollPosition: [.nearestHorizontalEdge, .nearestVerticalEdge]
        )
    }

    private func _menu(_ index: Int) -> NSMenu? {
        guard let model, let editor = model.editor else { return nil }
        let page = model.selection.contains(index) ? model.selection.first ?? index : index
        return NSMenu(nodes: LabelCommand.nodes(at: page, editor: editor))
    }

    private func _refresh(_ index: Int) {
        (grid.item(at: IndexPath(item: index, section: 0)) as? SheetItem)?.image = feed.image(index)
    }
}

final class SheetView: NSCollectionView {
    var onOpen: ((Int) -> Void)?
    var onWindow: (() -> Void)?
    var tools: (() -> PageTools?)?
    var pageMenu: ((Int) -> NSMenu?)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { onWindow?() }
    }

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        guard event.clickCount == 2, let path = indexPathForItem(at: convert(event.locationInWindow, from: nil)) else { return }
        onOpen?(path.item)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let path = indexPathForItem(at: convert(event.locationInWindow, from: nil)) else { return nil }
        return pageMenu?(path.item)
    }

    override func keyDown(with event: NSEvent) {
        switch event.specialKey {
        case .carriageReturn?, .enter?:
            if let path = selectionIndexPaths.first { onOpen?(path.item) }
        case .delete?, .deleteForward?:
            tools?()?.delete()
        default:
            super.keyDown(with: event)
        }
    }
}

extension SheetView: NSMenuItemValidation {
    @objc func copy(_ sender: Any?) {
        tools?()?.copy()
    }

    @objc func cut(_ sender: Any?) {
        tools?()?.cut()
    }

    @objc func paste(_ sender: Any?) {
        tools?()?.paste()
    }

    @objc func delete(_ sender: Any?) {
        tools?()?.delete()
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard let tools = tools?() else { return false }
        switch item.action {
        case #selector(copy(_:)): return tools.canEdit
        case #selector(cut(_:)), #selector(delete(_:)): return tools.canDelete
        case #selector(paste(_:)): return PageTools.canPaste
        case #selector(selectAll(_:)): return numberOfItems(inSection: 0) > 0
        default: return true
        }
    }
}

final class SheetItem: NSCollectionViewItem {
    static let id = NSUserInterfaceItemIdentifier("page")
    static let size = NSSize(width: 180, height: 236)

    private let cell = SheetCell()

    var image: CGImage? {
        get { cell.page.thumbnail }
        set { cell.page.thumbnail = newValue }
    }

    override var isSelected: Bool {
        didSet { cell.isSelected = isSelected }
    }

    override func loadView() {
        view = cell
    }

    func show(_ label: String, size: CGSize) {
        cell.label.stringValue = label
        cell.aspect = size
        image = nil
    }
}

final class SheetCell: NSView {
    let page = PageTile()
    let label = NSTextField(labelWithString: "")
    var isSelected = false {
        didSet { needsDisplay = true }
    }

    var aspect = CGSize(width: 1, height: 1) {
        didSet { needsLayout = true }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        label.font = .preferredFont(forTextStyle: .caption1)
        label.textColor = .secondaryLabelColor
        label.alignment = .center
        addSubview(page)
        addSubview(label)
    }

    required init?(coder: NSCoder) {
        nil
    }

    override var wantsUpdateLayer: Bool {
        true
    }

    override func updateLayer() {
        layer?.cornerRadius = 8
        layer?.backgroundColor = isSelected ? NSColor.selectedContentBackgroundColor.cgColor : nil
    }

    override func layout() {
        super.layout()
        let caption = label.intrinsicContentSize.height
        label.frame = CGRect(x: 8, y: 8, width: bounds.width - 16, height: caption)
        let box = CGRect(x: 8, y: 8 + caption + 4, width: bounds.width - 16, height: bounds.height - 20 - caption)
        let fit = min(box.width / max(aspect.width, 1), box.height / max(aspect.height, 1))
        let size = CGSize(width: (aspect.width * fit).rounded(), height: (aspect.height * fit).rounded())
        let origin = CGPoint(x: (box.midX - size.width / 2).rounded(), y: (box.midY - size.height / 2).rounded())
        page.frame = CGRect(origin: origin, size: size)
    }
}
