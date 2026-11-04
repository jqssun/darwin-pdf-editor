import AppKit
import Combine
import SwiftUI

@MainActor
final class ReaderWindowController: NSWindowController, NSWindowDelegate, NSMenuItemValidation {
    static let frameKey = "PDFEditor.reader.window"
    static let sidebarKey = "PDFEditor.reader.showsSidebar"

    static var main: ReaderWindowController? {
        NSApp.mainWindow?.windowController as? ReaderWindowController
    }

    let model: ReaderModel
    private let content: ReaderContentController
    private let split = NSSplitViewController()
    private let sidebar: NSSplitViewItem
    private let inspector: NSSplitViewItem
    private var changes: Set<AnyCancellable> = []
    private var editorChanges: AnyCancellable?
    private weak var editor: DocumentEditor?
    private weak var modes: NSToolbarItemGroup?
    private weak var sheet: NSToolbarItemGroup?
    private weak var zoom: NSToolbarItemGroup?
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
            inspector.maximumThickness = 270
        }
        sidebar.isCollapsed = !(UserDefaults.standard.object(forKey: Self.sidebarKey) as? Bool ?? true)
        inspector.isCollapsed = true
        split.splitViewItems = [sidebar, NSSplitViewItem(viewController: content), inspector]

        let window = NSWindow(contentViewController: split)
        window.styleMask.insert(.fullSizeContentView)
        window.collectionBehavior = [.fullScreenPrimary, .fullScreenAllowsTiling]
        super.init(window: window)
        let toolbar = NSToolbar(identifier: "PDFEditor.reader")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.centeredItemIdentifiers = [.mode]
        window.toolbar = toolbar
        window.setContentSize(NSSize(width: 900, height: 532))
        window.contentMinSize = NSSize(width: 720, height: 480 + window.frame.height - window.contentLayoutRect.height)
        window.center()
        window.setFrameUsingName(Self.frameKey)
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

    func windowDidResize(_ notification: Notification) {
        _saveFrame()
    }

    func windowDidMove(_ notification: Notification) {
        _saveFrame()
    }

    func windowWillClose(_ notification: Notification) {
        changes = []
        editorChanges = nil
        model.close()
    }

    private func _saveFrame() {
        guard let window, !window.styleMask.contains(.fullScreen) else { return }
        window.saveFrame(usingName: Self.frameKey)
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
        _validateZoom()
        if model.editor !== editor {
            editor = model.editor
            editorChanges = editor?.$mode.sink { [weak self] mode in
                self?.modes?.selectedIndex = mode?.tag ?? -1
            }
            if let notice = editor?.formFiller.notice {
                _alert(notice.title, notice.message) {}
            }
        }
        if let error = model.lastError {
            _alert(String(localized: "Can't Open PDF"), error) { [weak self] in self?.model.lastError = nil }
        }
    }

    private func _validateZoom() {
        zoom?.subitems.first?.isEnabled = model.canZoomOut
        zoom?.subitems.last?.isEnabled = model.canZoomIn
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
        switch item.action {
        case #selector(toggleContactSheet(_:)):
            item.state = model.contactSheet ? .on : .off
        case #selector(display(_:)):
            item.state = model.display.tag == item.tag ? .on : .off
        case #selector(searchMode(_:)):
            item.state = model.searchMode.tag == item.tag ? .on : .off
        case #selector(toggleInspector(_:)):
            item.title = inspector.isCollapsed ? String(localized: "Show Inspector") : String(localized: "Hide Inspector")
        case #selector(zoomIn(_:)):
            return model.canZoomIn
        case #selector(zoomOut(_:)):
            return model.canZoomOut
        case #selector(zoomToActualSize(_:)), #selector(fitWidth(_:)), #selector(fitPage(_:)),
             #selector(showFind(_:)), #selector(findNext(_:)),
             #selector(findPrevious(_:)), #selector(useSelectionForFind(_:)), #selector(jumpToSelection(_:)):
            break
        case #selector(chooseMode(_:)), #selector(hideTools(_:)):
            return !model.contactSheet
        case #selector(addBookmark(_:)):
            return model.editor != nil && !model.contactSheet
        case #selector(clearForm(_:)):
            return model.editor?.doc.fields.isEmpty == false
        case #selector(rotatePageLeft(_:)), #selector(rotatePageRight(_:)):
            return model.pageTools?.canEdit == true
        default:
            return model.editor != nil
        }
        return true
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

    @objc func toggleInspector(_ sender: Any?) {
        inspector.animator().isCollapsed = !inspector.isCollapsed
    }

    @objc func addBookmark(_ sender: Any?) {
        model.editor?.bookmark([model.currentPage], true)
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

    @objc private func _zoom(_ sender: NSToolbarItemGroup) {
        switch sender.selectedIndex {
        case 0: model.zoomOut()
        case 1: model.setZoom(1)
        case 2: model.zoomIn()
        default: break
        }
    }

    @objc private func _searchTyped(_ sender: NSSearchField) {
        model.query = sender.stringValue
    }
}

private extension NSToolbarItem.Identifier {
    static let mode = Self("PDFEditor.mode")
    static let zoom = Self("PDFEditor.zoom")
    static let contactSheet = Self("PDFEditor.contactSheet")
    static let search = Self("PDFEditor.search")
    static let inspector = Self("PDFEditor.inspector")
    static let inspectorSeparator = Self("PDFEditor.inspectorSeparator")
}

extension ReaderWindowController: NSToolbarDelegate {
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [
            .flexibleSpace,
            .toggleSidebar,
            .sidebarTrackingSeparator,
            .mode,
            .flexibleSpace,
            .zoom,
            .space,
            .contactSheet,
            .flexibleSpace,
            .search
        ] + _inspectorItems
    }

    private var _inspectorItems: [NSToolbarItem.Identifier] {
        if #available(macOS 14, *) {
            [.inspectorTrackingSeparator, .flexibleSpace, .toggleInspector]
        } else {
            [.inspectorSeparator, .flexibleSpace, .inspector]
        }
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(
        _ toolbar: NSToolbar,
        itemForItemIdentifier id: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        switch id {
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
            let group = NSToolbarItemGroup(
                itemIdentifier: id,
                images: [NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: title)].compactMap(\.self),
                selectionMode: .selectAny,
                labels: [title],
                target: self,
                action: #selector(_toggleSheet(_:))
            )
            group.label = title
            group.toolTip = title
            group.subitems.first?.toolTip = title
            group.setSelected(model.contactSheet, at: 0)
            sheet = group
            return group
        case .zoom:
            let segments = [
                (String(localized: "Zoom Out"), String(localized: "Scale document down"), "minus.magnifyingglass"),
                (String(localized: "Actual Size"), String(localized: "Display at actual size"), "1.magnifyingglass"),
                (String(localized: "Zoom In"), String(localized: "Scale document up"), "plus.magnifyingglass")
            ]
            let group = NSToolbarItemGroup(
                itemIdentifier: id,
                images: segments.compactMap { NSImage(systemSymbolName: $0.2, accessibilityDescription: $0.0) },
                selectionMode: .momentary,
                labels: segments.map(\.0),
                target: self,
                action: #selector(_zoom(_:))
            )
            group.label = String(localized: "Zoom")
            group.autovalidates = false
            for (item, segment) in zip(group.subitems, segments) {
                item.toolTip = segment.1
            }
            zoom = group
            _validateZoom()
            return group
        case .inspectorSeparator:
            return NSTrackingSeparatorToolbarItem(identifier: id, splitView: split.splitView, dividerIndex: 1)
        case .inspector:
            let item = NSToolbarItem(itemIdentifier: id)
            item.label = String(localized: "Inspector")
            item.toolTip = item.label
            item.image = NSImage(systemSymbolName: "sidebar.right", accessibilityDescription: item.label)
            item.action = #selector(toggleInspector(_:))
            return item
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
}
