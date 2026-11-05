#if os(macOS)
import AppKit
import Combine
import SwiftUI

@MainActor
final class ReaderController: NSWindowController, NSWindowDelegate, NSMenuItemValidation, NSToolbarItemValidation {
    static var main: ReaderController? {
        NSApp.mainWindow?.windowController as? ReaderController
    }

    let model: ReaderModel
    let content: ReaderContentController
    private let split = NSSplitViewController()
    let sidebar: NSSplitViewItem
    private let inspector: NSSplitViewItem
    var changes: Set<AnyCancellable> = []
    var editorChanges: AnyCancellable?
    weak var editor: DocumentEditor?
    private weak var modes: NSToolbarItemGroup?
    private weak var sheet: NSToolbarItemGroup?
    private weak var info: NSToolbarItemGroup?
    private weak var selection: NSToolbarItemGroup?
    private weak var search: NSSearchToolbarItem?
    var scheduled = false
    var alerting = false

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
        _teardown()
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

    func _syncControls() {
        sheet?.setSelected(model.contactSheet, at: 0)
        modes?.isEnabled = _canPickMode
        selection?.isEnabled = _canPickMode
    }

    func _show(mode: EditorMode?, marquee: Bool) {
        modes?.selectedIndex = mode?.tag ?? -1
        selection?.setSelected(marquee, at: 0)
    }

    private func _syncInfo() {
        guard let info else { return }
        info.setSelected(isInspectorShown, at: 0)
        info.toolTip = _infoHint
        info.subitems.first?.toolTip = info.toolTip
    }

    func _present(_ title: String, _ message: String, done: @escaping () -> Void) -> Bool {
        guard let window else { return false }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: String(localized: "OK"))
        alert.beginSheetModal(for: window) { _ in done() }
        return true
    }

    private static func _host(_ view: some View, width: CGFloat? = nil) -> NSViewController {
        let host = NSHostingController(rootView: view)
        host.sizingOptions = []
        if let width { host.view.frame.size.width = width }
        return host
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard let action = item.action else { return true }
        return item.apply(menuState(for: action, tag: item.tag))
    }

    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        switch item.action {
        case #selector(zoomIn(_:)), #selector(zoomOut(_:)): canPerform(item.action)
        default: true
        }
    }

    var isSidebarShown: Bool {
        get { !sidebar.isCollapsed }
        set { sidebar.animator().isCollapsed = !newValue }
    }

    var isInspectorShown: Bool {
        get { !inspector.isCollapsed }
        set { inspector.animator().isCollapsed = !newValue }
    }

    var canToggleInspector: Bool {
        window?.attachedSheet == nil
    }

    var physicalZoom: CGFloat? {
        NSScreen.physicalZoom(window?.screen)
    }

    var isEditingText: Bool {
        NSApp.keyWindow?.firstResponder is NSText
    }

    func askPage(_ text: String, numeric: Bool, done: @escaping (String) -> Void) {
        guard let window else { return }
        PageNumberPanel(text: text, numeric: numeric).begin(for: window, done: done)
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

extension ReaderController: NSToolbarDelegate {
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
            let group = _toggle(id, .contactSheet, action: #selector(_toggleSheet(_:)))
            group.setSelected(model.contactSheet, at: 0)
            sheet = group
            return group
        case .inspector:
            let group = _toggle(id, .inspector)
            info = group
            _syncInfo()
            return group
        case .zoom:
            let segments: [(entry: ToolbarEntry, help: String)] = [
                (.zoomOut, String(localized: "Scale document down")),
                (.actualSize, String(localized: "Display at actual size")),
                (.zoomIn, String(localized: "Scale document up"))
            ]
            let group = NSToolbarItemGroup(
                itemIdentifier: id,
                images: segments.compactMap { NSImage(systemSymbolName: $0.entry.symbol, accessibilityDescription: $0.entry.title) },
                selectionMode: .momentary,
                labels: segments.map(\.entry.title),
                target: self,
                action: nil
            )
            group.label = String(localized: "Zoom")
            group.controlRepresentation = .expanded
            for (item, segment) in zip(group.subitems, segments) {
                item.toolTip = segment.help
                item.target = self
                item.action = segment.entry.action
            }
            return group
        case .selection:
            let group = _toggle(id, .selection, label: String(localized: "Selection"))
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

    private func _toggle(
        _ id: NSToolbarItem.Identifier,
        _ entry: ToolbarEntry,
        label: String? = nil,
        action: Selector? = nil
    ) -> NSToolbarItemGroup {
        let label = label ?? entry.title
        let group = NSToolbarItemGroup(
            itemIdentifier: id,
            images: [NSImage(systemSymbolName: entry.symbol, accessibilityDescription: entry.title)].compactMap(\.self),
            selectionMode: .selectAny,
            labels: [label],
            target: self,
            action: action ?? entry.action
        )
        group.label = label
        group.toolTip = entry.title
        group.subitems.first?.toolTip = entry.title
        return group
    }
}

extension ViewCommands {
    static func item(_ id: NSToolbarItem.Identifier) -> NSToolbarItem {
        let label = String(localized: "View")
        let symbol = NSImage(systemSymbolName: "sidebar.leading", accessibilityDescription: nil)
        let title = NSMenuItem()
        title.image = symbol
        title.isHidden = true
        let menu = NSMenu(nodes: popup.map(\.plain))
        menu.insertItem(title, at: 0)
        let button = NSPopUpButton(frame: .zero, pullsDown: true)
        button.bezelStyle = .toolbar
        button.imagePosition = .imageOnly
        (button.cell as? NSPopUpButtonCell)?.arrowPosition = .noArrow
        button.menu = menu
        button.setAccessibilityLabel(String(localized: "View Menu"))
        let form = NSMenuItem(title: label, action: nil, keyEquivalent: "")
        form.image = symbol
        form.submenu = NSMenu(nodes: popup.map(\.plain))
        let item = NSToolbarItem(itemIdentifier: id)
        item.view = button
        item.label = label
        item.toolTip = String(localized: "Choose sidebar display")
        item.menuFormRepresentation = form
        return item
    }
}

extension NSToolbarItem.Identifier {
    static let selection = Self("PDFEditor.selection")
}


extension NSScreen {
    var displayID: CGDirectDisplayID? {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }

    static func physicalZoom(_ screen: NSScreen?) -> CGFloat? {
        guard let id = screen?.displayID, case let millimeters = CGDisplayScreenSize(id).width, millimeters > 0 else { return nil }
        let resolution = min(max(CGDisplayBounds(id).width / (millimeters / 25.4), 72), 360)
        return PageLayout.clamp(resolution / 72)
    }
}
#endif
