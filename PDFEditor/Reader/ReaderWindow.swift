import AppKit
import Combine
import SwiftUI

@MainActor
final class ReaderWindowController: NSWindowController, NSWindowDelegate, NSMenuItemValidation, NSToolbarItemValidation {
    static let sidebarKey = "PDFEditor.reader.showsSidebar"

    static var main: ReaderWindowController? {
        NSApp.mainWindow?.windowController as? ReaderWindowController
    }

    let model: ReaderModel
    let content: ReaderContentController
    private let split = NSSplitViewController()
    let sidebar: NSSplitViewItem
    private let inspector: NSSplitViewItem
    private var changes: Set<AnyCancellable> = []
    private var editorChanges: AnyCancellable?
    private weak var editor: DocumentEditor?
    private weak var modes: NSToolbarItemGroup?
    private weak var sheet: NSToolbarItemGroup?
    private weak var info: NSToolbarItemGroup?
    private weak var selection: NSToolbarItemGroup?
    private weak var search: NSSearchToolbarItem?
    private var scheduled = false
    private var alerting = false

    init(document: PDFFileDocument) {
        let model = ReaderModel()
        self.model = model
        content = ReaderContentController(model: model)
        sidebar = NSSplitViewItem(sidebarWithViewController: Self._host(SidebarView(model: model), width: 240))
        inspector = NSSplitViewItem(inspectorWithViewController: Self._host(InspectorView(model: model)))
        if #unavailable(macOS 14) {
            inspector.canCollapse = true
            inspector.minimumThickness = 270
        }
        inspector.maximumThickness = 500
        let main = NSSplitViewItem(viewController: content)
        if #available(macOS 26, *) {
            main.automaticallyAdjustsSafeAreaInsets = true
        }
        sidebar.isCollapsed = !(UserDefaults.standard.object(forKey: Self.sidebarKey) as? Bool ?? true)
        inspector.isCollapsed = true
        split.splitViewItems = [sidebar, main, inspector]

        let window = NSWindow(contentViewController: split)
        window.styleMask.insert(.fullSizeContentView)
        window.collectionBehavior.insert(.fullScreenPrimary)
        super.init(window: window)
        let toolbar = NSToolbar(identifier: "PDFEditor.reader")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.centeredItemIdentifiers = [.mode]
        window.toolbar = toolbar
        window.setContentSize(NSSize(width: 900, height: 532))
        window.contentMinSize = NSSize(width: 213, height: 107)
        window.center()
        window.delegate = self
        _observe()
        _open(document)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    func reload() {
        guard let document = document as? PDFFileDocument else { return }
        model.close()
        _open(document)
    }

    override func synchronizeWindowTitleWithDocumentName() {
        super.synchronizeWindowTitleWithDocumentName()
        model.fileURL = (document as? NSDocument)?.fileURL
    }

    func windowWillClose(_ notification: Notification) {
        changes = []
        editorChanges = nil
        model.close()
    }

    private func _open(_ document: PDFFileDocument) {
        let name = document.fileURL?.deletingPathExtension().lastPathComponent ?? String(localized: "Untitled")
        model.open(document.data ?? Data(), name: name, document: document, undoManager: document.undoManager)
    }

    private func _observe() {
        model.objectWillChange
            .sink { [weak self] in self?._schedule() }
            .store(in: &changes)
        model.showInspector
            .sink { [weak self] shows in
                guard let self, inspector.isCollapsed == shows else { return }
                inspector.animator().isCollapsed = !shows
            }
            .store(in: &changes)
        sidebar.publisher(for: \.isCollapsed)
            .dropFirst()
            .sink { UserDefaults.standard.set(!$0, forKey: Self.sidebarKey) }
            .store(in: &changes)
        inspector.publisher(for: \.isCollapsed)
            .sink { [weak self] _ in self?._syncInfo() }
            .store(in: &changes)
        model.$query
            .sink { [weak self] query in
                guard let field = self?.search?.searchField, field.stringValue != query else { return }
                field.stringValue = query
            }
            .store(in: &changes)
        model.findRequested
            .sink { [weak self] in self?.search?.beginSearchInteraction() }
            .store(in: &changes)
    }

    private func _schedule() {
        guard !scheduled else { return }
        scheduled = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?._sync() }
        }
    }

    private func _sync() {
        scheduled = false
        content.sync()
        sheet?.setSelected(model.contactSheet, at: 0)
        modes?.isEnabled = _canPickMode
        selection?.isEnabled = _canPickMode
        if model.editor !== editor {
            editor = model.editor
            editorChanges = editor.map { editor in
                editor.$mode.combineLatest(editor.$tool).sink { [weak self, weak editor] mode, tool in
                    self?.modes?.selectedIndex = mode?.tag ?? -1
                    self?.selection?.setSelected(tool === editor?.marquee, at: 0)
                }
            }
            if let notice = editor?.formFiller.notice {
                _alert(notice.title, notice.message) {}
            }
        }
        if let error = model.lastError {
            _alert(String(localized: "Can't Open PDF"), error) { [weak self] in self?.model.lastError = nil }
        }
    }

    private func _syncInfo() {
        guard let info else { return }
        let shown = !inspector.isCollapsed
        info.setSelected(shown, at: 0)
        info.toolTip = shown ? String(localized: "Hide the Inspector") : String(localized: "Show the Inspector")
        info.subitems.first?.toolTip = info.toolTip
    }

    private var _canPickMode: Bool {
        model.editor != nil && !model.contactSheet
    }

    private func _alert(_ title: String, _ message: String, done: @escaping () -> Void) {
        guard !alerting, let window else { return }
        alerting = true
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: String(localized: "OK"))
        alert.beginSheetModal(for: window) { [weak self] _ in
            self?.alerting = false
            done()
        }
    }

    private static func _host(_ view: some View, width: CGFloat? = nil) -> NSViewController {
        let host = NSHostingController(rootView: view)
        host.sizingOptions = []
        if let width { host.view.frame.size.width = width }
        return host
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if let valid = validateNavigation(item) ?? validateView(item) { return valid }
        switch item.action {
        case #selector(toggleContactSheet(_:)):
            item.state = model.contactSheet ? .on : .off
        case #selector(display(_:)):
            item.state = model.display.tag == item.tag ? .on : .off
            return !model.contactSheet
        case #selector(searchMode(_:)):
            item.state = model.searchMode.tag == item.tag ? .on : .off
        case #selector(toggleInspectorShown(_:)):
            item.title = inspector.isCollapsed ? String(localized: "Show Inspector") : String(localized: "Hide Inspector")
        case #selector(shape(_:)):
            item.isHidden = !ShapeKind(tag: item.tag).isOffered
        default:
            break
        }
        return _validate(item.action)
    }

    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        switch item.action {
        case #selector(zoomIn(_:)), #selector(zoomOut(_:)): _validate(item.action)
        default: true
        }
    }

    private func _validate(_ action: Selector?) -> Bool {
        switch action {
        case #selector(toggleInspectorShown(_:)):
            window?.attachedSheet == nil
        case #selector(zoomIn(_:)):
            model.canZoomIn
        case #selector(zoomOut(_:)):
            model.canZoomOut
        case #selector(toggleContactSheet(_:)), #selector(display(_:)), #selector(searchMode(_:)),
             #selector(zoomToActualSize(_:)), #selector(fitWidth(_:)), #selector(fitPage(_:)),
             #selector(showFind(_:)), #selector(findNext(_:)), #selector(findPrevious(_:)),
             #selector(useSelectionForFind(_:)), #selector(centerSelectionInVisibleArea(_:)):
            true
        case #selector(chooseMode(_:)), #selector(hideTools(_:)):
            !model.contactSheet
        case #selector(addBookmark(_:)):
            model.editor?.doc.canBookmark == true && !model.contactSheet
        case #selector(clearForm(_:)):
            model.editor?.doc.fields.isEmpty == false
        case #selector(rotatePageLeft(_:)), #selector(rotatePageRight(_:)):
            model.pageTools?.canEdit == true
        default:
            model.editor != nil
        }
    }

    @objc func toggleContactSheet(_ sender: Any?) {
        model.toggleContactSheet()
    }

    @objc func display(_ sender: NSMenuItem) {
        model.display = PageDisplay(tag: sender.tag)
    }

    @objc func zoomIn(_ sender: Any?) {
        model.zoomIn()
    }

    @objc func zoomOut(_ sender: Any?) {
        model.zoomOut()
    }

    @objc func zoomToActualSize(_ sender: Any?) {
        model.setZoom(1)
    }

    @objc func fitWidth(_ sender: Any?) {
        model.fitWidth()
    }

    @objc func fitPage(_ sender: Any?) {
        model.fitPage()
    }

    @objc func chooseMode(_ sender: NSMenuItem) {
        model.editor?.choose(EditorMode(tag: sender.tag))
    }

    @objc func hideTools(_ sender: Any?) {
        model.editor?.choose(nil)
    }

    @objc func toggleInspectorShown(_ sender: Any?) {
        inspector.animator().isCollapsed = !inspector.isCollapsed
    }

    @objc func insertBlankPage(_ sender: Any?) {
        model.pageTools?.insert()
    }

    @objc func rotatePageLeft(_ sender: Any?) {
        model.pageTools?.rotate(by: -90)
    }

    @objc func rotatePageRight(_ sender: Any?) {
        model.pageTools?.rotate(by: 90)
    }

    @objc private func _toggleSheet(_ sender: NSToolbarItemGroup) {
        if sender.isSelected(at: 0) != model.contactSheet { model.toggleContactSheet() }
    }

    @objc private func _pickMode(_ sender: NSToolbarItemGroup) {
        guard sender.selectedIndex >= 0 else { return }
        model.editor?.choose(EditorMode(tag: sender.selectedIndex))
    }

    @objc private func _searchTyped(_ sender: NSSearchField) {
        model.query = sender.stringValue
    }
}

private extension NSToolbarItem.Identifier {
    static let view = Self("PDFEditor.view")
    static let mode = Self("PDFEditor.mode")
    static let zoom = Self("PDFEditor.zoom")
    static let contactSheet = Self("PDFEditor.contactSheet")
    static let search = Self("PDFEditor.search")
    static let inspector = Self("PDFEditor.inspector")
}

extension ReaderWindowController: NSToolbarDelegate {
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [
            .flexibleSpace,
            .view,
            .sidebarTrackingSeparator,
            .mode,
            .flexibleSpace,
            .zoom,
            .space,
            .contactSheet,
            .flexibleSpace,
            .inspector,
            .search
        ]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar) + [.selection]
    }

    func toolbar(
        _ toolbar: NSToolbar,
        itemForItemIdentifier id: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        switch id {
        case .view:
            return ViewCommands.item(id)
        case .mode:
            let group = NSToolbarItemGroup(
                itemIdentifier: id,
                titles: EditorMode.allCases.map(\.title),
                selectionMode: .selectOne,
                labels: nil,
                target: self,
                action: #selector(_pickMode(_:))
            )
            group.label = String(localized: "Mode")
            group.view?.setAccessibilityLabel(group.label)
            for (item, mode) in zip(group.subitems, EditorMode.allCases) {
                item.toolTip = mode.help
            }
            group.selectedIndex = model.editor?.mode?.tag ?? -1
            group.isEnabled = _canPickMode
            modes = group
            return group
        case .contactSheet:
            let title = String(localized: "Contact Sheet")
            let group = _toggle(id, title: title, symbol: "square.grid.2x2", action: #selector(_toggleSheet(_:)))
            group.setSelected(model.contactSheet, at: 0)
            sheet = group
            return group
        case .inspector:
            let group = _toggle(id, title: String(localized: "Inspector"), symbol: "info", action: #selector(toggleInspectorShown(_:)))
            info = group
            _syncInfo()
            return group
        case .zoom:
            let segments = [
                (
                    String(localized: "Zoom Out"),
                    String(localized: "Scale document down"),
                    "minus.magnifyingglass",
                    #selector(zoomOut(_:))
                ),
                (
                    String(localized: "Actual Size"),
                    String(localized: "Display at actual size"),
                    "1.magnifyingglass",
                    #selector(zoomToActualSize(_:))
                ),
                (
                    String(localized: "Zoom In"),
                    String(localized: "Scale document up"),
                    "plus.magnifyingglass",
                    #selector(zoomIn(_:))
                )
            ]
            let group = NSToolbarItemGroup(
                itemIdentifier: id,
                images: segments.compactMap { NSImage(systemSymbolName: $0.2, accessibilityDescription: $0.0) },
                selectionMode: .momentary,
                labels: segments.map(\.0),
                target: self,
                action: nil
            )
            group.label = String(localized: "Zoom")
            group.controlRepresentation = .expanded
            for (item, segment) in zip(group.subitems, segments) {
                item.toolTip = segment.1
                item.target = self
                item.action = segment.3
            }
            return group
        case .selection:
            let group = ViewCommands.selectionItem(target: self)
            group.isEnabled = _canPickMode
            selection = group
            return group
        case .search:
            let item = NSSearchToolbarItem(itemIdentifier: id)
            item.searchField.placeholderString = String(localized: "Search")
            item.searchField.sendsSearchStringImmediately = true
            item.searchField.target = self
            item.searchField.action = #selector(_searchTyped(_:))
            item.searchField.searchMenuTemplate = NSMenu(nodes: FindCommands.modes)
            search = item
            return item
        default:
            return nil
        }
    }

    private func _toggle(_ id: NSToolbarItem.Identifier, title: String, symbol: String, action: Selector) -> NSToolbarItemGroup {
        let group = NSToolbarItemGroup(
            itemIdentifier: id,
            images: [NSImage(systemSymbolName: symbol, accessibilityDescription: title)].compactMap(\.self),
            selectionMode: .selectAny,
            labels: [title],
            target: self,
            action: action
        )
        group.label = title
        group.toolTip = title
        group.subitems.first?.toolTip = title
        return group
    }
}
