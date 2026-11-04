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
    private let sidebar: NSSplitViewItem
    private let inspector: NSSplitViewItem
    private var changes: Set<AnyCancellable> = []
    private var editorChanges: AnyCancellable?
    private weak var editor: DocumentEditor?
    private weak var modes: NSToolbarItemGroup?
    private weak var sheet: NSToolbarItemGroup?
    private weak var zoomField: NSTextField?
    private weak var search: NSSearchToolbarItem?
    private var scheduled = false
    private var alerting = false

    init(document: PDFFileDocument) {
        let model = ReaderModel()
        self.model = model
        content = ReaderContentController(model: model)
        sidebar = NSSplitViewItem(sidebarWithViewController: Self._host(SidebarView(model: model), width: 240))
        let panel = Self._host(InspectorView(model: model), width: 300)
        if #available(macOS 14, *) {
            inspector = NSSplitViewItem(inspectorWithViewController: panel)
        } else {
            inspector = NSSplitViewItem(viewController: panel)
        }
        let split = NSSplitViewController()
        split.splitView.isVertical = true
        split.splitView.dividerStyle = .thin
        sidebar.minimumThickness = 200
        sidebar.collapseBehavior = .preferResizingSiblingsWithFixedSplitView
        sidebar.isCollapsed = !(UserDefaults.standard.object(forKey: Self.sidebarKey) as? Bool ?? true)
        inspector.minimumThickness = 260
        inspector.maximumThickness = NSSplitViewItem.unspecifiedDimension
        inspector.canCollapse = true
        inspector.holdingPriority = .defaultLow + 10
        inspector.collapseBehavior = .preferResizingSiblingsWithFixedSplitView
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
        model.$showsInspector
            .sink { [weak self] shows in
                guard let self, inspector.isCollapsed == shows else { return }
                inspector.animator().isCollapsed = !shows
            }
            .store(in: &changes)
        inspector.publisher(for: \.isCollapsed)
            .sink { [weak self] collapsed in
                guard let model = self?.model, model.showsInspector == collapsed else { return }
                model.showsInspector = !collapsed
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
        if let zoomField, zoomField.currentEditor() == nil {
            zoomField.stringValue = model.zoomText
        }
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

    private static func _host(_ view: some View, width: CGFloat) -> NSViewController {
        let host = NSHostingController(rootView: view)
        host.sizingOptions = []
        host.view.frame.size.width = width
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
        case #selector(toggleInspectorShown(_:)):
            item.title = model.showsInspector ? String(localized: "Hide Inspector") : String(localized: "Show Inspector")
        case #selector(zoomIn(_:)), #selector(zoomOut(_:)), #selector(zoomToActualSize(_:)), #selector(fitWidth(_:)),
             #selector(fitPage(_:)),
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

    @objc func toggleInspectorShown(_ sender: Any?) {
        model.showsInspector.toggle()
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

    @objc private func _zoomTyped(_ sender: NSTextField) {
        if let zoom = try? Double(sender.stringValue, format: ReaderModel.zoomStyle) {
            model.setZoom(CGFloat(zoom))
        }
        sender.stringValue = model.zoomText
    }

    @objc private func _searchTyped(_ sender: NSSearchField) {
        model.query = sender.stringValue
    }
}

private extension NSToolbarItem.Identifier {
    static let mode = Self("PDFEditor.mode")
    static let zoom = Self("PDFEditor.zoom")
    static let zoomOut = Self("PDFEditor.zoomOut")
    static let zoomIn = Self("PDFEditor.zoomIn")
    static let contactSheet = Self("PDFEditor.contactSheet")
    static let inspector = Self("PDFEditor.inspector")
    static let search = Self("PDFEditor.search")
}

extension ReaderWindowController: NSToolbarDelegate {
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [
            .flexibleSpace,
            .toggleSidebar,
            .sidebarTrackingSeparator,
            .mode,
            .flexibleSpace,
            .zoomOut,
            .zoom,
            .zoomIn,
            .space,
            .contactSheet,
            .inspector,
            .flexibleSpace,
            .search
        ]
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
        case .inspector:
            return _button(id, String(localized: "Inspector"), "sidebar.right", #selector(toggleInspectorShown(_:)))
        case .zoom:
            let field = NSTextField(string: model.zoomText)
            field.placeholderString = String(localized: "Zoom")
            field.alignment = .center
            field.bezelStyle = .roundedBezel
            field.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
            field.target = self
            field.action = #selector(_zoomTyped(_:))
            field.widthAnchor.constraint(equalToConstant: 52).isActive = true
            zoomField = field
            let item = NSToolbarItem(itemIdentifier: id)
            item.label = String(localized: "Zoom")
            item.view = field
            return item
        case .zoomOut:
            return _button(id, String(localized: "Zoom Out"), "minus.magnifyingglass", #selector(zoomOut(_:)))
        case .zoomIn:
            return _button(id, String(localized: "Zoom In"), "plus.magnifyingglass", #selector(zoomIn(_:)))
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

    private func _button(_ id: NSToolbarItem.Identifier, _ title: String, _ symbol: String, _ action: Selector) -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: id)
        item.label = title
        item.toolTip = title
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        item.action = action
        return item
    }
}
