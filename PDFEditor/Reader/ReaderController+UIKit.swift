#if os(iOS)
import Combine
import SwiftUI
import UIKit

@MainActor
final class ReaderController: UIViewController, MenuValidating {
    static var main: ReaderController? {
        SceneDelegate.active?.browser.reader
    }

    let model: ReaderModel
    let content: ReaderContentController
    let document: PDFFileDocument
    var changes: Set<AnyCancellable> = []
    var editorChanges: AnyCancellable?
    weak var editor: DocumentEditor?
    var scheduled = false
    var alerting = false
    private let split = UISplitViewController(style: .doubleColumn)
    private let sidebar: UIHostingController<SidebarView>
    private let inspector: UIHostingController<InspectorView>
    private let search = UISearchController(searchResultsController: nil)
    private lazy var info = _item(.inspector)
    private lazy var sheet = _item(.contactSheet)
    private lazy var selection = _item(.selection)
    private lazy var more = UIBarButtonItem.more { MainMenu.more }
    private lazy var find = UIBarButtonItem(image: UIImage(systemName: "magnifyingglass"), primaryAction: UIAction { [weak self] _ in self?._find() })
    private lazy var done = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in self?.performClose(nil) })
    private lazy var display = _displayItem()
    private lazy var name = UIBarButtonItem(customView: titleLabel)
    private let titleLabel = UILabel()
    private var modes: UISegmentedControl?
    private var modeMenu: UIButton?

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
            split.setViewController(inspector, for: .inspector)
            split.minimumInspectorColumnWidth = 270
            split.maximumInspectorColumnWidth = 500
        } else {
            content.pane = inspector
        }
        document.reader = self
        model.fileURL = document.fileURL
        _setUpBar()
        _observe()
        _open(document)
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
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if content.document?.becomeFirstResponder() != true { becomeFirstResponder() }
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        guard previous?.horizontalSizeClass != traitCollection.horizontalSizeClass else { return }
        _setUpTools()
        if traitCollection.horizontalSizeClass == .compact, content.isPaneShown {
            content.undock()
            _syncInfo()
        }
    }

    override var canBecomeFirstResponder: Bool {
        true
    }

    override var undoManager: UndoManager? {
        document.undoManager
    }

    func reload() {
        model.close()
        _open(document)
    }

    func close(then done: (@MainActor () -> Void)? = nil) {
        _endEditing()
        document.close { [weak self] _ in
            MainActor.assumeIsolated { self?._dismiss(then: done) }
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
            if #available(iOS 26, *) { return split.isShowing(.inspector) }
            return content.isPaneShown || presentedViewController === inspector && !inspector.isBeingDismissed
        }
        set {
            guard newValue != isInspectorShown else { return }
            if #available(iOS 26, *) {
                if newValue { split.show(.inspector) } else { split.hide(.inspector) }
            } else if traitCollection.horizontalSizeClass != .compact {
                content.isPaneShown = newValue
            } else if newValue {
                _presentInspector()
            } else if presentedViewController === inspector {
                dismiss(animated: true)
            }
            _syncInfo()
        }
    }

    var canToggleInspector: Bool {
        presentedViewController == nil || presentedViewController === inspector && inspector.presentedViewController == nil
    }

    var physicalZoom: CGFloat? {
        nil
    }

    var isEditingText: Bool {
        let responder = UIResponder.firstResponder
        return responder is UITextField || responder is UITextView
    }

    func askPage(_ text: String, numeric: Bool, done: @escaping (String) -> Void) {
        Task {
            if let page = await PageNumberPanel.ask(text, numeric: numeric) { done(page) }
        }
    }

    func _present(_ title: String, _ message: String, done: @escaping () -> Void) -> Bool {
        Task {
            _ = await Alert.show(title, info: message, buttons: [String(localized: "OK")])
            done()
        }
        return true
    }

    func _syncControls() {
        content.navigationItem.title = model.fileName
        titleLabel.text = model.fileName
        modes?.isEnabled = _canPickMode
        modeMenu?.isEnabled = _canPickMode
        selection.isEnabled = _canPickMode
        sheet.isSelected = model.contactSheet
        _syncInfo()
    }

    func _show(mode: EditorMode?, marquee: Bool) {
        modes?.selectedSegmentIndex = mode?.tag ?? UISegmentedControl.noSegment
        modeMenu.map { _configure($0, mode: mode) }
        selection.isSelected = marquee
        content.view.setNeedsLayout()
    }

    private func _observe() {
        model.objectWillChange
            .sink { [weak self] in self?._schedule() }
            .store(in: &changes)
        model.showInspector
            .sink { [weak self] shows in
                guard let self, isInspectorShown != shows, canToggleInspector else { return }
                isInspectorShown = shows
            }
            .store(in: &changes)
        model.$query
            .sink { [weak self] query in
                guard let bar = self?.search.searchBar, bar.text ?? "" != query else { return }
                bar.text = query
            }
            .store(in: &changes)
        model.$searchMode
            .sink { [weak self] mode in self?.search.searchBar.selectedScopeButtonIndex = mode.tag }
            .store(in: &changes)
        model.findRequested
            .sink { [weak self] in self?._find() }
            .store(in: &changes)
    }

    private func _setUpBar() {
        titleLabel.font = .preferredFont(forTextStyle: .headline)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.lineBreakMode = .byTruncatingMiddle
        titleLabel.accessibilityTraits = .header
        titleLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 240).isActive = true
        find.accessibilityLabel = String(localized: "Search")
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
        _setUpTools()
    }

    private func _displayItem() -> UIBarButtonItem {
        let item = UIBarButtonItem(
            title: String(localized: "View"),
            image: UIImage(systemName: "sidebar.leading"),
            primaryAction: nil,
            menu: UIMenu(children: [UIMenu.deferred { ViewCommands.popup.map(\.plain) }])
        )
        item.accessibilityLabel = String(localized: "View Menu")
        return item
    }

    private func _find() {
        if #available(iOS 26, *) {
            search.isActive = true
        } else if search.presentingViewController == nil {
            content.present(search, animated: true)
        }
        DispatchQueue.main.async { [weak self] in self?.search.searchBar.becomeFirstResponder() }
    }

    private func _setUpTools() {
        let compact = traitCollection.horizontalSizeClass == .compact
        let mode: UIView
        if compact {
            let button = UIButton(configuration: .plain())
            button.showsMenuAsPrimaryAction = true
            button.accessibilityLabel = String(localized: "Mode")
            _configure(button, mode: model.editor?.mode)
            modeMenu = button
            modes = nil
            mode = button
        } else {
            let control = UISegmentedControl(items: EditorMode.allCases.map(\.title))
            control.accessibilityLabel = String(localized: "Mode")
            control.selectedSegmentIndex = model.editor?.mode?.tag ?? UISegmentedControl.noSegment
            control.addAction(UIAction { [weak self, weak control] _ in
                guard let index = control?.selectedSegmentIndex, index >= 0 else { return }
                self?.model.editor?.choose(EditorMode(tag: index))
            }, for: .valueChanged)
            modes = control
            modeMenu = nil
            mode = control
        }
        let item = content.navigationItem
        let searches: [UIBarButtonItem] = if #available(iOS 26, *) { [] } else { [find] }
        item.titleView = mode
        item.leftBarButtonItems = compact ? [done, display] : [done, display, name]
        item.rightBarButtonItems = [more] + searches + [info] + (compact ? [] : [selection, sheet])
        _syncControls()
    }

    private func _configure(_ button: UIButton, mode: EditorMode?) {
        var config = button.configuration ?? .plain()
        config.title = mode?.title ?? String(localized: "Mode")
        if #available(iOS 16, *) {
            config.indicator = .popup
        } else {
            config.image = UIImage(systemName: "chevron.up.chevron.down")
            config.imagePlacement = .trailing
            config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(scale: .small)
        }
        button.configuration = config
        button.menu = UIMenu(options: .singleSelection, children: EditorMode.allCases.map { item in
            UIAction(title: item.title, state: item == mode ? .on : .off) { [weak self] _ in self?.model.editor?.choose(item) }
        })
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
        guard sender is UICommand || sender is MenuSender, responds(to: action) else {
            return super.canPerformAction(action, withSender: sender)
        }
        return menuState(for: action, tag: MenuSender.tag(of: sender)).enabled
    }

    override func validate(_ command: UICommand) {
        super.validate(command)
        command.apply(menuState(for: command.action, tag: MenuSender.tag(of: command)))
    }

    func documentState(for action: Selector) -> MenuState? {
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
        UIResponder.firstResponder?.undoManager ?? undoManager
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
                guard let url = await DocumentPicker.present(picker).first, let browser = self.presentingViewController as? DocumentBrowser
                else { return }
                self.close { DocumentBrowser.open(url, from: browser) }
            }
        }
    }

    @objc func revertDocumentToSaved(_ sender: Any?) {
        Task {
            let confirmed = await Confirm.ask(
                String(localized: "Do you want to revert to the most recently saved version of the document “\(model.fileName)”?"),
                info: String(localized: "Your current changes will be lost."),
                action: String(localized: "Revert")
            )
            if confirmed { document.revertToSaved() }
        }
    }

    @objc func shareDocument(_ sender: Any?) {
        _save { [weak self] _ in
            guard let self else { return }
            let share = UIActivityViewController(activityItems: [document.fileURL], applicationActivities: nil)
            share.popoverPresentationController?.barButtonItem = more
            UIViewController.top?.presentAfterTransition(share)
        }
    }

    private func _save(checkpoint: Bool = false, _ done: @escaping @MainActor (Bool) -> Void) {
        _endEditing()
        document.save(checkpoint: checkpoint) { saved in
            MainActor.assumeIsolated {
                if !saved { DocumentBrowser.fail(self.document.failure) }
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
    }

    func splitViewControllerDidExpand(_ svc: UISplitViewController) {
        sidebar.navigationController?.isNavigationBarHidden = true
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
        _syncInfo()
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
