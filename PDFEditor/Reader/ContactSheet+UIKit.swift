#if os(iOS)
import UIKit

extension ContactGrid: UICollectionViewDataSource, UICollectionViewDelegate, UICollectionViewDataSourcePrefetching {
    var editItem: UIBarButtonItem {
        grid.editItem
    }

    var isEditing: Bool {
        grid.isEditing
    }

    func _setUp() {
        grid.allowsSelectionDuringEditing = true
        grid.allowsMultipleSelectionDuringEditing = true
        grid.backgroundColor = .systemBackground
        grid.register(SheetCell.self, forCellWithReuseIdentifier: SheetCell.id)
        grid.dataSource = self
        grid.prefetchDataSource = self
        grid.delegate = self
        grid.onPick = { [weak self] in self?._note() }
    }

    func _open(_ index: Int) {
        model?.leaveSheet(to: index)
    }

    func _mark(_ model: ReaderModel) {
        model.sheetEditing = grid.isEditing
        grid.current = model.currentPage
        if grid.isEditing {
            _select(model.selection)
        } else if model.selection != _current(model) {
            model.selection = _current(model)
        }
    }

    private func _note() {
        model?.sheetEditing = grid.isEditing
        guard let model, !grid.isEditing else { return note() }
        model.selection = _current(model)
    }

    private func _current(_ model: ReaderModel) -> IndexSet {
        IndexSet(integer: model.currentPage).filteredIndexSet { $0 < count }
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

    func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        feed.prefetch(indexPaths.map(\.item))
    }

    func collectionView(_ collectionView: UICollectionView, cancelPrefetchingForItemsAt indexPaths: [IndexPath]) {
        feed.cancel(indexPaths.map(\.item))
    }

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        guard let cell = cell as? SheetCell else { return }
        cell.page.thumbnail = feed.show(indexPath.item)
        grid.mark(cell, at: indexPath.item)
    }

    func collectionView(_ collectionView: UICollectionView, didEndDisplaying cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        feed.hide(indexPath.item)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        if grid.isEditing { note() } else { _open(indexPath.item) }
    }

    func collectionView(_ collectionView: UICollectionView, didDeselectItemAt indexPath: IndexPath) {
        if grid.isEditing { note() }
    }

    func collectionView(_ collectionView: UICollectionView, shouldBeginMultipleSelectionInteractionAt indexPath: IndexPath) -> Bool {
        true
    }

    func collectionView(_ collectionView: UICollectionView, didBeginMultipleSelectionInteractionAt indexPath: IndexPath) {
        grid.isEditing = true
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

extension ReaderModel {
    var _sheetExit: Reveal {
        sheetSpot ?? Reveal(page: currentPage)
    }

    func leaveSheet(to page: Int) {
        if page != currentPage { _push(sheetSpot) }
        sheetSpot = Reveal(page: page)
        toggleContactSheet()
    }

    func noteInserted(_ pages: Range<Int>) {
        guard contactSheet else { return }
        let shift = PageShift.insert(pages.count, at: pages.lowerBound)
        let moved = { (page: Int) in shift.map(page) ?? page }
        selection = IndexSet(selection.map(moved))
        if let spot = sheetSpot { sheetSpot?.page = moved(spot.page) }
        noteVisiblePage(moved(currentPage))
    }

    func noteRemoved(_ pages: IndexSet, count: Int) {
        guard contactSheet else { return }
        let shift = PageShift.remove(pages)
        let current = shift.map(currentPage) ?? min(pages.first ?? 0, count - 1)
        selection = sheetEditing ? [] : [current]
        if let spot = sheetSpot { sheetSpot = shift.map(spot.page).map { Reveal(page: $0, point: spot.point) } }
        noteVisiblePage(current)
    }
}

extension SheetLayout {
    static func item(fitting width: CGFloat) -> CGSize {
        let room = width - inset.left - inset.right
        let count = max(2, Int((room + spacing) / (item.width + spacing)))
        let side = max(((room - spacing * CGFloat(count - 1)) / CGFloat(count)).rounded(.down), 1)
        return CGSize(width: side, height: (side * item.height / item.width).rounded())
    }
}

final class SheetView: UICollectionView {
    var onOpen: ((Int) -> Void)?
    var onWindow: (() -> Void)?
    var onPick: (() -> Void)?
    var tools: (() -> PageTools?)?
    var pageMenu: ((Int) -> [MenuNode]?)?
    var current = 0 {
        didSet { if current != oldValue { _markVisible() } }
    }

    private let flow: UICollectionViewFlowLayout

    private(set) lazy var editItem = UIBarButtonItem(
        title: Self._editTitle(isEditing),
        image: nil,
        primaryAction: UIAction { [weak self] _ in self?.isEditing.toggle() },
        menu: nil
    )

    init() {
        let flow = UICollectionViewFlowLayout()
        flow.minimumInteritemSpacing = SheetLayout.spacing
        flow.minimumLineSpacing = SheetLayout.spacing
        flow.sectionInset = SheetLayout.inset
        self.flow = flow
        super.init(frame: .zero, collectionViewLayout: flow)
        contentInsetAdjustmentBehavior = .always
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override var isEditing: Bool {
        didSet {
            guard isEditing != oldValue else { return }
            if !isEditing { allowsMultipleSelection = false }
            _pick([])
            editItem.title = Self._editTitle(isEditing)
            editItem.style = isEditing ? .done : .plain
            _markVisible()
            onPick?()
        }
    }

    var picked: Set<IndexPath> {
        Set(indexPathsForSelectedItems ?? [])
    }

    var chosen: Int? {
        isEditing ? picked.min()?.item : current
    }

    func select(_ paths: Set<IndexPath>) {
        if picked != paths { _pick(paths) }
    }

    func tile(at index: Int) -> PageTile? {
        (cellForItem(at: IndexPath(item: index, section: 0)) as? SheetCell)?.page
    }

    func reveal(_ path: IndexPath) {
        layoutIfNeeded()
        scrollToItem(at: path, at: .centeredVertically, animated: false)
    }

    func mark(_ cell: SheetCell, at item: Int) {
        cell.mark(current: !isEditing && item == current, checks: isEditing)
    }

    func menu(for index: Int) -> UIContextMenuConfiguration? {
        guard let nodes = pageMenu?(index), !nodes.isEmpty else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in UIMenu(nodes: nodes, from: self) }
    }

    override func layoutSubviews() {
        let width = bounds.width - adjustedContentInset.left - adjustedContentInset.right
        if width > 0 { flow.itemSize = SheetLayout.item(fitting: width) }
        super.layoutSubviews()
    }

    override var canBecomeFirstResponder: Bool {
        true
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { onWindow?() }
    }

    override var keyCommands: [UIKeyCommand]? {
        [(KeyCommand.newline, #selector(openSelected)), (.deleteBackward, #selector(delete(_:))), (.deleteForward, #selector(delete(_:)))]
            .compactMap { UIKeyCommand($0, action: $1) }
    }

    override func copy(_ sender: Any?) {
        tools?()?.copy()
    }

    override func cut(_ sender: Any?) {
        tools?()?.cut()
    }

    override func paste(_ sender: Any?) {
        tools?()?.paste()
    }

    override func delete(_ sender: Any?) {
        tools?()?.delete()
    }

    override func selectAll(_ sender: Any?) {
        isEditing = true
        _pick(Set((0 ..< numberOfItems(inSection: 0)).map { IndexPath(item: $0, section: 0) }))
        onPick?()
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        let edits = [#selector(copy(_:)), #selector(cut(_:)), #selector(paste(_:)), #selector(delete(_:)), #selector(selectAll(_:))]
        return edits.contains(action) ? allows(action) : super.canPerformAction(action, withSender: sender)
    }

    private func _markVisible() {
        for path in indexPathsForVisibleItems {
            if let cell = cellForItem(at: path) as? SheetCell { mark(cell, at: path.item) }
        }
    }

    private func _pick(_ paths: Set<IndexPath>) {
        picked.subtracting(paths).forEach { deselectItem(at: $0, animated: false) }
        paths.subtracting(picked).forEach { selectItem(at: $0, animated: false, scrollPosition: []) }
    }

    private static func _editTitle(_ editing: Bool) -> String {
        editing ? String(localized: "Done") : String(localized: "Select")
    }
}

final class SheetCell: UICollectionViewCell {
    static let id = "page"
    private static let boxSide: CGFloat = 32
    private static let boxInset: CGFloat = 12
    private static let badgeHeight: CGFloat = 24
    private static let badgeGap: CGFloat = 8
    private static let badgePad: CGFloat = 5
    private static let badgeWidth: CGFloat = 26
    private static let radius: CGFloat = 4

    let page = PageTile()
    private let label = UILabel()
    private let badge = UIView()
    private let border = CAShapeLayer()
    private let box = UIImageView()
    private var aspect = CGSize(width: 1, height: 1)
    private var current = false
    private var checks = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.font = .systemFont(ofSize: 15)
        label.textAlignment = .center
        badge.layer.cornerRadius = Self.radius
        badge.clipsToBounds = true
        border.fillColor = nil
        box.contentMode = .scaleAspectFit
        box.isHidden = true
        box.layer.shadowColor = UIColor.black.cgColor
        box.layer.shadowOpacity = 0.35
        box.layer.shadowRadius = 2
        box.layer.shadowOffset = .zero
        isAccessibilityElement = true
        contentView.addSubview(page)
        contentView.layer.addSublayer(border)
        contentView.addSubview(box)
        contentView.addSubview(badge)
        badge.addSubview(label)
        _syncMark()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override var isSelected: Bool {
        didSet { _syncMark() }
    }

    func show(_ text: String, size: CGSize) {
        label.text = text
        accessibilityLabel = String(localized: "Page \(text)")
        aspect = size
        page.thumbnail = nil
        setNeedsLayout()
    }

    func mark(current: Bool, checks: Bool) {
        self.current = current
        self.checks = checks
        box.isHidden = !checks
        _syncMark()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let bounds = contentView.bounds
        let area = CGRect(x: 0, y: 0, width: bounds.width, height: max(bounds.height - Self.badgeGap - Self.badgeHeight, 1))
        page.frame = SheetLayout.fit(aspect, in: area)
        let side = Self.boxSide, inset = Self.boxInset
        box.frame = CGRect(x: page.frame.maxX - inset - side, y: page.frame.minY + inset, width: side, height: side)
        let width = min(max(label.intrinsicContentSize.width + 2 * Self.badgePad, Self.badgeWidth), bounds.width)
        let left = ((bounds.width - width) / 2).rounded()
        badge.frame = CGRect(x: left, y: area.maxY + Self.badgeGap, width: width, height: Self.badgeHeight)
        label.frame = badge.bounds.insetBy(dx: Self.badgePad, dy: 0)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        border.frame = page.frame
        border.path = UIBezierPath(roundedRect: CGRect(origin: .zero, size: page.frame.size), cornerRadius: Self.radius).cgPath
        CATransaction.commit()
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        _syncMark()
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        _syncMark()
    }

    private func _syncMark() {
        let marked = checks ? isSelected : current
        badge.backgroundColor = marked ? .tintColor : .clear
        accessibilityTraits = marked ? [.button, .selected] : .button
        label.textColor = marked ? .white : UIColor.label.withAlphaComponent(0.5)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        border.lineWidth = marked ? 3 : 0.5
        border.strokeColor = (marked ? tintColor : UIColor.label.withAlphaComponent(0.3)).resolvedColor(with: traitCollection).cgColor
        CATransaction.commit()
        let colors = UIImage.SymbolConfiguration(paletteColors: marked ? [.white, tintColor] : [.white])
        box.image = UIImage(systemName: marked ? "checkmark.circle.fill" : "circle", withConfiguration: colors)
    }
}
#endif
