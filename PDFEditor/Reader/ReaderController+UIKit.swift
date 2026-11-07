#if os(iOS)
import Combine
import SwiftUI
import UIKit

@MainActor
final class ReaderController: UIViewController {
    private static let _side: CGFloat = 236

    static func of(_ owner: UIResponder?) -> ReaderController? {
        owner.flatMap { sequence(first: $0, next: \.next).lazy.compactMap { $0 as? ReaderController }.first }
    }

    let model: ReaderModel
    let content: ReaderContentController
    let document: PDFFileDocument
    let binding = ReaderBinding()
    private let split = UISplitViewController(style: .doubleColumn)
    private let sidebar: UIHostingController<SidebarView>
    private let inspector: UIHostingController<InspectorView>
    private let search = UISearchController(searchResultsController: nil)
    private lazy var info = _item(.inspector)
    private lazy var sheet = _item(.contactSheet)
    private lazy var selection = _item(.selection)
    private lazy var more = UIBarButtonItem.more(from: self) { MainMenu.more }
    private lazy var find = UIBarButtonItem(
        image: UIImage(systemName: "magnifyingglass"),
        primaryAction: UIAction { [weak self] _ in self?._focusSearch() }
    )
    private lazy var done = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in self?.performClose(nil) })
    private lazy var back = UIBarButtonItem(image: UIImage(systemName: "chevron.backward"), primaryAction: UIAction { [weak self] _ in
        self?.performClose(nil)
    })
    private lazy var summary = UIBarButtonItem(image: UIImage(systemName: "list.bullet"), primaryAction: UIAction { [weak self] _ in
        self?.toggleHideSidebar(nil)
    })
    private lazy var options = _optionsSheet()
    private lazy var close = UIBarButtonItem(title: String(localized: "Close"), primaryAction: UIAction { [weak self] _ in
        self?.toggleContactSheet(nil)
    })
    private lazy var display = UIBarButtonItem.menu(String(localized: "View"), symbol: "sidebar.leading", from: self) {
        ViewCommands.popup.map(\.plain)
    }

    private lazy var name = UIBarButtonItem(customView: titleLabel)
    private let titleLabel = UILabel()
    private let modes = UISegmentedControl(items: EditorMode.allCases.map(\.title))
    private let modeMenu = UIButton(configuration: .plain())
    private var layout: (phone: Bool, narrow: Bool)?
    private var shownBottom: [UIBarButtonItem] = []

    init(document: PDFFileDocument) {
        self.document = document
        let model = ReaderModel()
        self.model = model
        content = ReaderContentController(model: model)
        sidebar = UIHostingController(rootView: SidebarView(model: model))
        inspector = UIHostingController(rootView: InspectorView(model: model))
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
        split.delegate = self
        split.preferredSplitBehavior = .tile
        split.displayModeButtonVisibility = .never
        split.preferredPrimaryColumnWidth = 240
        let shows = UserDefaults.standard.object(forKey: Self.sidebarKey) as? Bool ?? false
        split.preferredDisplayMode = shows ? .oneBesideSecondary : .secondaryOnly
        split.setViewController(sidebar, for: .primary)
        split.setViewController(content, for: .secondary)
        sidebar.navigationController?.isNavigationBarHidden = true
        sidebar.navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
            self?.isSidebarShown = false
        })
        if #available(iOS 26, *) {
            split.minimumInspectorColumnWidth = 270
            split.maximumInspectorColumnWidth = 500
        } else {
            content.pane = inspector
        }
        document.reader = self
        model.fileURL = document.fileURL
        _setUpBar()
        binding.bind(self)
        binding.keep(model.$searchMode.sink { [weak self] mode in self?.search.searchBar.selectedScopeButtonIndex = mode.tag })
        binding.keep(model.$selection.sink { [weak self] in self?._syncTitle($0) })
        binding.keep(model.showOptions.sink { [weak self] in self?._showOptions($0) })
        content.resized = { [weak self] in self?._fit(width: $0) }
        _open(document, on: self)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        addChild(split)
        view.fill(split.view)
        split.didMove(toParent: self)
        _placeInspector()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        _syncToolbar()
        if content.document?.becomeFirstResponder() != true { becomeFirstResponder() }
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        guard previous?.horizontalSizeClass != traitCollection.horizontalSizeClass else { return }
        _fit(width: content.viewIfLoaded?.bounds.width ?? .infinity)
        guard let coordinator = transitionCoordinator else { return _moveInspector() }
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in self?._moveInspector() }
    }

    override var canBecomeFirstResponder: Bool {
        true
    }

    override var undoManager: UndoManager? {
        document.undoManager
    }

    func reload() {
        model.close()
        _open(document, on: self)
    }

    func close(then done: (@MainActor () -> Void)? = nil) {
        _endEditing()
        document.close { [weak self] closed in
            MainActor.assumeIsolated { if closed { self?._dismiss(then: done) } }
        }
    }

    private func _endEditing() {
        view.window?.endEditing(true)
        model.editor?.pending.values.forEach { $0() }
    }

    private func _dismiss(then done: (@MainActor () -> Void)?) {
        _teardown()
        (presentingViewController as? DocumentBrowser)?.reader = nil
        presentingViewController?.dismiss(animated: true) { done?() }
    }

    var isSidebarShown: Bool {
        get {
            if split.isCollapsed { return sidebar.navigationController?.topViewController === sidebar }
            return split.displayMode != .secondaryOnly
        }
        set {
            if newValue {
                split.show(.primary)
            } else if split.isCollapsed {
                split.show(.secondary)
            } else {
                split.hide(.primary)
            }
        }
    }

    var isInspectorShown: Bool {
        get {
            if _column, #available(iOS 26, *) { return split.isShowing(.inspector) }
            return content.isPaneShown || _isSheetShown
        }
        set {
            guard newValue != isInspectorShown else { return }
            if _column, #available(iOS 26, *) {
                if newValue { split.show(.inspector) } else { split.hide(.inspector) }
            } else if !newValue {
                content.isPaneShown = false
                if _isSheetShown { dismiss(animated: true) }
            } else if _compact {
                _presentInspector()
            } else {
                content.isPaneShown = true
            }
            _syncInfo()
        }
    }

    private var _compact: Bool {
        traitCollection.horizontalSizeClass == .compact
    }

    private var _column: Bool {
        guard #available(iOS 26, *) else { return false }
        return !_compact
    }

    private var _isSheetShown: Bool {
        presentedViewController === inspector && !inspector.isBeingDismissed
    }

    var canToggleInspector: Bool {
        presentedViewController == nil || presentedViewController === inspector && inspector.presentedViewController == nil
    }

    var physicalZoom: CGFloat? {
        nil
    }

    var isEditingText: Bool {
        let responder = firstResponder
        return responder is UITextField || responder is UITextView
    }

    func askPage(_ text: String, numeric: Bool, done: @escaping (String) -> Void) {
        Task {
            if let page = await PageNumberPanel.ask(text, numeric: numeric, on: self) { done(page) }
        }
    }

    func _present(_ title: String, _ message: String, done: @escaping () -> Void) -> Bool {
        Task {
            _ = await AlertPanel.show(title, info: message, buttons: [String(localized: "OK")], on: self)
            done()
        }
        return true
    }

    func _syncControls() {
        modes.isEnabled = _canPickMode
        modeMenu.isEnabled = _canPickMode
        selection.isEnabled = _canPickMode
        sheet.isSelected = model.contactSheet
        _showBar(model.editor?.mode)
        _syncItems()
    }

    func _show(mode: EditorMode?, marquee: Bool) {
        modes.selectedSegmentIndex = mode?.tag ?? UISegmentedControl.noSegment
        _configure(modeMenu, mode: mode)
        selection.isSelected = marquee
        _showBar(mode)
    }

    func _showInspector(_ shows: Bool) {
        guard isInspectorShown != shows, canToggleInspector else { return }
        isInspectorShown = shows
    }

    func _setQuery(_ query: String) {
        guard search.searchBar.text ?? "" != query else { return }
        search.searchBar.text = query
    }

    func _focusSearch() {
        if #available(iOS 26, *), !search.isActive {
            search.isActive = true
        } else if #unavailable(iOS 26), search.presentingViewController == nil {
            content.present(search, animated: true) { [weak self] in self?.search.searchBar.becomeFirstResponder() }
        } else {
            search.searchBar.becomeFirstResponder()
        }
    }

    private func _showBar(_ mode: EditorMode?) {
        content.bar.view.isHidden = model.editor == nil || mode == nil && !model.contactSheet
    }

    private func _setUpBar() {
        titleLabel.font = .preferredFont(forTextStyle: .headline)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.lineBreakMode = .byTruncatingMiddle
        titleLabel.accessibilityTraits = .header
        titleLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 240).isActive = true
        display.accessibilityLabel = String(localized: "View Menu")
        find.accessibilityLabel = String(localized: "Search")
        back.accessibilityLabel = String(localized: "Back")
        summary.accessibilityLabel = String(localized: "Sidebar")
        modes.accessibilityLabel = String(localized: "Mode")
        modes.addAction(UIAction { [weak self, weak modes] _ in
            guard let index = modes?.selectedSegmentIndex, index >= 0 else { return }
            self?.model.editor?.choose(EditorMode(tag: index))
        }, for: .valueChanged)
        modeMenu.addAction(UIAction { [weak self] _ in self?._pickMode() }, for: .touchUpInside)
        modeMenu.accessibilityLabel = String(localized: "Mode")
        _configure(modeMenu, mode: nil)
        search.delegate = self
        search.searchResultsUpdater = self
        search.obscuresBackgroundDuringPresentation = false
        search.searchBar.placeholder = String(localized: "Search")
        search.searchBar.scopeButtonTitles = SearchMode.allCases.map(\.title)
        search.searchBar.delegate = self
        if #available(iOS 26, *) {
            let item = content.navigationItem
            search.hidesNavigationBarDuringPresentation = false
            item.searchController = search
            item.hidesSearchBarWhenScrolling = false
            item.preferredSearchBarPlacement = .integratedButton
        }
        content.definesPresentationContext = true
        _fit(width: .infinity)
    }

    private func _fit(width: CGFloat) {
        let phone = traitCollection.userInterfaceIdiom == .phone || _compact
        let narrow = phone || width < modes.intrinsicContentSize.width + 2 * Self._side
        guard layout?.phone != phone || layout?.narrow != narrow else { return }
        layout = (phone, narrow)
        if model.compact != phone { model.compact = phone }
        _syncItems()
    }

    private func _syncItems() {
        let item = content.navigationItem
        let leading: [UIBarButtonItem], trailing: [UIBarButtonItem], title: UIView?, bottom: [UIBarButtonItem]
        if let grid = content.grid {
            (leading, trailing, title, bottom) = ([close], [grid.editItem], nil, [])
        } else if layout?.phone != true {
            let searches: [UIBarButtonItem] = if #available(iOS 26, *) { [] } else { [find] }
            let wide = layout?.narrow == false
            leading = [done, display] + (wide ? [name] : [])
            trailing = [more] + searches + [info] + (wide ? [selection, sheet] : [])
            (title, bottom) = (wide ? modes : modeMenu, [])
        } else {
            (leading, trailing, title, bottom) = ([back], [more], modeMenu, [sheet, _searchItem, summary, info])
        }
        if item.leftBarButtonItems != leading { item.leftBarButtonItems = leading }
        if item.rightBarButtonItems != trailing { item.rightBarButtonItems = trailing }
        if item.titleView !== title { item.titleView = title }
        if bottom != shownBottom {
            shownBottom = bottom
            content.setToolbarItems(Array(bottom.flatMap { [$0, .flexibleSpace()] }.dropLast()), animated: false)
        }
        _syncToolbar()
        if #available(iOS 26, *) { _syncSearch(item) }
        _syncTitle(model.selection)
    }

    private func _syncToolbar() {
        let hidden = shownBottom.isEmpty
        if let navigation = content.navigationController, navigation.isToolbarHidden != hidden {
            navigation.setToolbarHidden(hidden, animated: false)
        }
    }

    private var _searchItem: UIBarButtonItem {
        if #available(iOS 26, *) { return content.navigationItem.searchBarPlacementBarButtonItem }
        return find
    }

    @available(iOS 26, *)
    private func _syncSearch(_ item: UINavigationItem) {
        let shown = content.grid == nil ? search : nil
        guard item.searchController !== shown else { return }
        if shown == nil, search.isActive { search.isActive = false }
        item.searchController = shown
    }

    private func _syncTitle(_ picked: IndexSet) {
        if titleLabel.text != model.fileName { titleLabel.text = model.fileName }
        let title = content.grid.map { $0.isEditing ? String(localized: "\(picked.count) Pages Selected") : model.fileName }
        if content.navigationItem.title != title { content.navigationItem.title = title }
    }

    private func _configure(_ button: UIButton, mode: EditorMode?) {
        var config = UIButton.Configuration.gray()
        config.cornerStyle = .medium
        config.title = mode?.title ?? String(localized: "Mode")
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer {
            var out = $0
            out.font = .systemFont(ofSize: 15, weight: .medium)
            return out
        }
        config.baseForegroundColor = .label
        config.image = UIImage(systemName: "chevron.up.chevron.down")
        config.imagePlacement = .trailing
        config.imagePadding = 2
        config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(scale: .small)
        button.configuration = config
        button.sizeToFit()
    }

    private func _pickMode() {
        guard presentedViewController == nil, let editor = model.editor else { return }
        let picker = UIHostingController(rootView: ModePicker(current: editor.mode) { [weak self] mode in
            self?.dismiss(animated: true)
            self?.model.editor?.choose(mode)
        })
        picker.title = String(localized: "Tools")
        let navigation = UINavigationController(rootViewController: picker)
        _presentSheet(navigation, height: CGFloat(EditorMode.allCases.count) * ModePicker.row + navigation.navigationBar.intrinsicContentSize.height + 16)
    }

    private func _optionsSheet() -> UINavigationController {
        let panel = UIHostingController(rootView: FormatPanel(model: model))
        panel.title = String(localized: "Format")
        return UINavigationController(rootViewController: panel)
    }

    private func _showOptions(_ shows: Bool) {
        guard shows else {
            if presentedViewController === options { options.dismiss(animated: true) }
            return
        }
        guard model.editor?.hasOptions == true, presentedViewController !== options else { return }
        guard presentedViewController === inspector else {
            if presentedViewController == nil { _presentSheet(options, height: nil) }
            return
        }
        inspector.dismiss(animated: true) { [weak self] in
            guard let self else { return }
            _syncInfo()
            _presentSheet(options, height: nil)
        }
    }

    private func _presentSheet(_ sheet: UIViewController, height: CGFloat?) {
        sheet.modalPresentationStyle = .pageSheet
        if let controller = sheet.sheetPresentationController {
            if #available(iOS 16, *), let height {
                controller.detents = [.custom { _ in height }]
            } else {
                controller.detents = [.medium(), .large()]
            }
            controller.prefersGrabberVisible = true
            controller.delegate = self
        }
        present(sheet, animated: true)
    }

    private func _item(_ entry: ToolbarEntry) -> UIBarButtonItem {
        let item = UIBarButtonItem(title: entry.title, image: UIImage(systemName: entry.symbol), primaryAction: UIAction { [weak self] _ in
            _ = self?.perform(entry.action, with: nil)
        })
        item.accessibilityLabel = entry.title
        return item
    }

    private func _syncInfo() {
        info.isSelected = isInspectorShown
        info.accessibilityHint = _infoHint
    }

    private func _placeInspector() {
        guard #available(iOS 26, *) else { return }
        let column = _column ? inspector : nil
        if split.viewController(for: .inspector) !== column { split.setViewController(column, for: .inspector) }
    }

    private func _moveInspector() {
        let docked: Bool
        if #available(iOS 26, *) { docked = split.viewController(for: .inspector) != nil && split.isShowing(.inspector) } else { docked = content.isPaneShown }
        if _compact, docked {
            if #available(iOS 26, *) { split.hide(.inspector) } else { content.undock() }
            _placeInspector()
            _presentInspector()
        } else if !_compact, _isSheetShown {
            inspector.dismissAfterTransition { [weak self] in
                guard let self else { return }
                _placeInspector()
                if _column, #available(iOS 26, *) { split.show(.inspector) } else { content.isPaneShown = true }
                _syncInfo()
            }
        } else {
            _placeInspector()
        }
        _syncInfo()
    }

    private func _presentInspector() {
        guard presentedViewController == nil else { return }
        content.undock()
        inspector.modalPresentationStyle = .pageSheet
        if let sheet = inspector.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.largestUndimmedDetentIdentifier = .medium
            sheet.prefersGrabberVisible = true
            sheet.delegate = self
        }
        presentAfterTransition(inspector)
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        guard sender is UICommand, responds(to: action) else { return super.canPerformAction(action, withSender: sender) }
        return _state(action, sender).enabled
    }

    override func validate(_ command: UICommand) {
        super.validate(command)
        command.apply(_state(command.action, command))
    }

    private func _state(_ action: Selector, _ sender: Any?) -> MenuState {
        _documentState(action) ?? menuState(for: action, tag: MenuSender.tag(of: sender))
    }

    private func _documentState(_ action: Selector) -> MenuState? {
        switch action {
        case #selector(undo(_:)):
            let manager = _undo
            return MenuState(enabled: manager?.canUndo == true, title: manager?.undoMenuItemTitle)
        case #selector(redo(_:)):
            let manager = _undo
            return MenuState(enabled: manager?.canRedo == true, title: manager?.redoMenuItemTitle)
        case #selector(performClose(_:)), #selector(saveDocument(_:)), #selector(shareDocument(_:)):
            return MenuState()
        case #selector(saveDocumentAs(_:)):
            return MenuState(enabled: model.editor != nil)
        case #selector(revertDocumentToSaved(_:)):
            return MenuState(enabled: document.edits != 0)
        default:
            return nil
        }
    }

    private var _undo: UndoManager? {
        firstResponder.undoManager ?? undoManager
    }

    @objc func undo(_ sender: Any?) {
        _undo?.undo()
    }

    @objc func redo(_ sender: Any?) {
        _undo?.redo()
    }

    override func performClose(_ sender: Any?) {
        close()
    }

    @objc func saveDocument(_ sender: Any?) {
        _save(checkpoint: true) { _ in }
    }

    @objc func saveDocumentAs(_ sender: Any?) {
        _save { [weak self] in
            guard let self, $0 else { return }
            let picker = UIDocumentPickerViewController(forExporting: [document.fileURL], asCopy: true)
            Task {
                guard let url = await DocumentPicker.present(picker, on: self).first,
                      let browser = self.presentingViewController as? DocumentBrowser
                else { return }
                self.close { browser.open(url) }
            }
        }
    }

    @objc func revertDocumentToSaved(_ sender: Any?) {
        Task {
            let confirmed = await Confirm.ask(
                String(localized: "Do you want to revert to the most recently saved version of the document “\(model.fileName)”?"),
                info: String(localized: "Your current changes will be lost."),
                action: String(localized: "Revert"),
                on: self
            )
            if confirmed { document.revertToSaved() }
        }
    }

    @objc func shareDocument(_ sender: Any?) {
        _save { [weak self] _ in
            guard let self else { return }
            let share = UIActivityViewController(activityItems: [document.fileURL], applicationActivities: nil)
            share.popoverPresentationController?.barButtonItem = more
            top.presentAfterTransition(share)
        }
    }

    @objc func printDocument(_ sender: Any?) {
        _actions.print(from: more)
    }

    private func _save(checkpoint: Bool = false, _ done: @escaping @MainActor (Bool) -> Void) {
        _endEditing()
        document.save(checkpoint: checkpoint) { saved in
            MainActor.assumeIsolated {
                if !saved { DocumentBrowser.fail(self.document.failure, saving: true, on: self) }
                done(saved)
            }
        }
    }
}

extension ReaderController: UISplitViewControllerDelegate {
    func splitViewController(
        _ svc: UISplitViewController,
        topColumnForCollapsingToProposedTopColumn proposedTopColumn: UISplitViewController.Column
    ) -> UISplitViewController.Column {
        .secondary
    }

    func splitViewControllerDidCollapse(_ svc: UISplitViewController) {
        sidebar.navigationController?.isNavigationBarHidden = false
        _syncToolbar()
    }

    func splitViewControllerDidExpand(_ svc: UISplitViewController) {
        sidebar.navigationController?.isNavigationBarHidden = true
        _syncToolbar()
    }

    func splitViewController(_ svc: UISplitViewController, willShow column: UISplitViewController.Column) {
        if column == .primary, !svc.isCollapsed { UserDefaults.standard.set(true, forKey: Self.sidebarKey) }
    }

    func splitViewController(_ svc: UISplitViewController, willHide column: UISplitViewController.Column) {
        if column == .primary, !svc.isCollapsed { UserDefaults.standard.set(false, forKey: Self.sidebarKey) }
    }

    @available(iOS 26, *)
    func splitViewController(_ svc: UISplitViewController, didShow column: UISplitViewController.Column) {
        if column == .inspector { _syncInfo() }
    }

    @available(iOS 26, *)
    func splitViewController(_ svc: UISplitViewController, didHide column: UISplitViewController.Column) {
        if column == .inspector { _syncInfo() }
    }
}

extension ReaderController: UISheetPresentationControllerDelegate {
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        if presentationController.presentedViewController === options, let editor = model.editor, !editor.pointer.selection.isEmpty {
            editor.pointer.deselect(editor: editor)
        }
        _syncInfo()
    }
}

extension ReaderController: UISearchControllerDelegate {
    func didPresentSearchController(_ searchController: UISearchController) {
        searchController.searchBar.becomeFirstResponder()
    }
}

private struct ModePicker: View {
    let current: EditorMode?
    let pick: (EditorMode) -> Void

    static let row: CGFloat = 44

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(EditorMode.allCases) { mode in
                    Button { pick(mode) } label: {
                        HStack(spacing: 16) {
                            Image(systemName: mode.symbol)
                                .frame(width: 24)
                            Text(mode.title)
                            Spacer()
                            if mode == current {
                                Image(systemName: "checkmark")
                                    .foregroundColor(.accentColor)
                            }
                        }
                        .foregroundColor(.primary)
                        .padding(.horizontal, 16)
                        .frame(height: Self.row)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if mode != EditorMode.allCases.last {
                        Divider().padding(.leading, 56)
                    }
                }
            }
        }
    }
}

extension ReaderController: UISearchResultsUpdating, UISearchBarDelegate {
    func updateSearchResults(for controller: UISearchController) {
        model.query = controller.searchBar.text ?? ""
    }

    func searchBar(_ searchBar: UISearchBar, selectedScopeButtonIndexDidChange index: Int) {
        model.searchMode = SearchMode(tag: index)
    }
}
#endif
