#if os(iOS)
import UIKit

extension ContactGrid: UICollectionViewDataSource, UICollectionViewDelegate {
    func _setUp() {
        let layout = UICollectionViewFlowLayout()
        layout.itemSize = SheetLayout.item
        layout.minimumInteritemSpacing = SheetLayout.spacing
        layout.minimumLineSpacing = SheetLayout.spacing
        layout.sectionInset = SheetLayout.inset
        grid.collectionViewLayout = layout
        grid.allowsMultipleSelection = true
        grid.backgroundColor = .systemBackground
        grid.register(SheetCell.self, forCellWithReuseIdentifier: SheetCell.id)
        grid.dataSource = self
        grid.delegate = self
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: SheetCell.id, for: indexPath)
        if let cell = cell as? SheetCell, let size = aspect(indexPath.item) {
            cell.show(label(indexPath.item), size: size)
        }
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        (cell as? SheetCell)?.page.thumbnail = feed.show(indexPath.item)
    }

    func collectionView(_ collectionView: UICollectionView, didEndDisplaying cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        feed.hide(indexPath.item)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        picked([indexPath.item])
    }

    func collectionView(_ collectionView: UICollectionView, didDeselectItemAt indexPath: IndexPath) {
        note()
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        grid.menu(for: indexPath.item)
    }

    @available(iOS 16, *)
    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        indexPaths.first.flatMap { grid.menu(for: $0.item) }
    }
}

final class SheetView: UICollectionView {
    var onOpen: ((Int) -> Void)?
    var onWindow: (() -> Void)?
    var tools: (() -> PageTools?)?
    var pageMenu: ((Int) -> [MenuNode]?)?

    init() {
        super.init(frame: .zero, collectionViewLayout: UICollectionViewFlowLayout())
        let open = UITapGestureRecognizer(target: self, action: #selector(_open(_:)))
        open.numberOfTapsRequired = 2
        addGestureRecognizer(open)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    var picked: Set<IndexPath> {
        Set(indexPathsForSelectedItems ?? [])
    }

    func select(_ paths: Set<IndexPath>) {
        guard picked != paths else { return }
        picked.subtracting(paths).forEach { deselectItem(at: $0, animated: false) }
        paths.subtracting(picked).forEach { selectItem(at: $0, animated: false, scrollPosition: []) }
        if let first = paths.min(), !indexPathsForVisibleItems.contains(first) {
            scrollToItem(at: first, at: .centeredVertically, animated: false)
        }
    }

    func tile(at index: Int) -> PageTile? {
        (cellForItem(at: IndexPath(item: index, section: 0)) as? SheetCell)?.page
    }

    func reveal(_ path: IndexPath) {
        layoutIfNeeded()
        scrollToItem(at: path, at: .centeredVertically, animated: false)
    }

    func menu(for index: Int) -> UIContextMenuConfiguration? {
        guard let nodes = pageMenu?(index), !nodes.isEmpty else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in UIMenu(nodes: nodes) }
    }

    override var canBecomeFirstResponder: Bool {
        true
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { onWindow?() }
    }

    override var keyCommands: [UIKeyCommand]? {
        [(KeyCommand.newline, #selector(_openSelected)), (.deleteBackward, #selector(delete(_:))), (.deleteForward, #selector(delete(_:)))]
            .compactMap { UIKeyCommand($0, action: $1) }
    }

    override func selectAll(_ sender: Any?) {
        select(Set((0 ..< numberOfItems(inSection: 0)).map { IndexPath(item: $0, section: 0) }))
        (delegate as? ContactGrid)?.note()
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        let edits = [#selector(copy(_:)), #selector(cut(_:)), #selector(paste(_:)), #selector(delete(_:)), #selector(selectAll(_:))]
        return edits.contains(action) ? allows(action) : super.canPerformAction(action, withSender: sender)
    }

    @objc private func _open(_ gesture: UITapGestureRecognizer) {
        guard let path = indexPathForItem(at: gesture.location(in: self)) else { return }
        onOpen?(path.item)
    }

    @objc private func _openSelected() {
        if let path = picked.min() { onOpen?(path.item) }
    }
}

final class SheetCell: UICollectionViewCell {
    static let id = "page"

    let page = PageTile()
    private let label = UILabel()
    private var aspect = CGSize(width: 1, height: 1)

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.layer.cornerRadius = 8
        label.font = .preferredFont(forTextStyle: .caption1)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .secondaryLabel
        label.textAlignment = .center
        contentView.addSubview(page)
        contentView.addSubview(label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override var isSelected: Bool {
        didSet { contentView.backgroundColor = isSelected ? .tintColor : nil }
    }

    func show(_ text: String, size: CGSize) {
        label.text = text
        aspect = size
        page.thumbnail = nil
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let caption = label.intrinsicContentSize.height
        (label.frame, page.frame) = SheetLayout.frames(in: contentView.bounds, caption: caption, aspect: aspect, flipped: true)
    }
}
#endif
