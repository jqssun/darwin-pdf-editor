#if os(macOS)
import AppKit

extension ContactGrid: NSCollectionViewDataSource, NSCollectionViewDelegate {
    func _setUp() {
        let layout = NSCollectionViewFlowLayout()
        layout.itemSize = SheetLayout.item
        layout.minimumInteritemSpacing = SheetLayout.spacing
        layout.minimumLineSpacing = SheetLayout.spacing
        layout.sectionInset = SheetLayout.inset
        grid.collectionViewLayout = layout
        grid.isSelectable = true
        grid.allowsMultipleSelection = true
        grid.allowsEmptySelection = true
        grid.focusRingType = .none
        grid.backgroundColors = [.windowBackgroundColor]
        grid.register(SheetItem.self, forItemWithIdentifier: SheetItem.id)
        grid.dataSource = self
        grid.delegate = self
        scroll.documentView = grid
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
    }

    func _open(_ index: Int) {
        model?.openPage(index)
    }

    func _mark(_ model: ReaderModel) {
        _select(model.selection)
    }

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        count
    }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let item = collectionView.makeItem(withIdentifier: SheetItem.id, for: indexPath)
        if let item = item as? SheetItem, let size = aspect(indexPath.item) {
            item.show(label(indexPath.item), size: size)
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
        picked(indexPaths.map(\.item))
    }

    func collectionView(_ collectionView: NSCollectionView, didDeselectItemsAt indexPaths: Set<IndexPath>) {
        note()
    }
}

extension ReaderModel {
    var _sheetExit: Reveal {
        Reveal(page: currentPage)
    }

    func noteInserted(_ pages: Range<Int>) {
        select(IndexSet(integersIn: pages))
    }

    func noteRemoved(_ pages: IndexSet, count: Int) {
        if let first = pages.first { select([min(first, count - 1)]) }
    }
}

final class SheetView: NSCollectionView {
    var onOpen: ((Int) -> Void)?
    var onWindow: (() -> Void)?
    var tools: (() -> PageTools?)?
    var pageMenu: ((Int) -> [MenuNode]?)?

    var picked: Set<IndexPath> {
        selectionIndexPaths
    }

    var chosen: Int? {
        picked.min()?.item
    }

    func select(_ paths: Set<IndexPath>) {
        guard selectionIndexPaths != paths else { return }
        selectionIndexPaths = paths
        scrollToItems(at: paths, scrollPosition: .nearestHorizontalEdge)
    }

    func tile(at index: Int) -> PageTile? {
        (item(at: IndexPath(item: index, section: 0)) as? SheetItem)?.tile
    }

    func reveal(_ path: IndexPath) {
        layoutSubtreeIfNeeded()
        scrollToItems(at: [path], scrollPosition: [.nearestHorizontalEdge, .nearestVerticalEdge])
    }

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
        return pageMenu?(path.item).map { NSMenu(nodes: $0) }
    }

    override func keyDown(with event: NSEvent) {
        switch event.specialKey {
        case .carriageReturn?, .enter?:
            openSelected()
        case .delete?, .deleteForward?:
            tools?()?.delete()
        default:
            super.keyDown(with: event)
        }
    }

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
}

extension SheetView: NSMenuItemValidation {
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        allows(item.action)
    }
}

final class SheetItem: NSCollectionViewItem {
    static let id = NSUserInterfaceItemIdentifier("page")

    private let cell = SheetCell()

    var tile: PageTile {
        cell.page
    }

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
        (label.frame, page.frame) = SheetLayout.frames(in: bounds, caption: caption, aspect: aspect, flipped: false)
    }
}
#endif
