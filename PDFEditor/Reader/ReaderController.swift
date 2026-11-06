import Combine
import Foundation

@MainActor
final class ReaderBinding {
    private struct _Chrome: Equatable {
        let title: String
        let editing: Bool
        let sheet: Bool
    }

    private weak var reader: ReaderController?
    private weak var editor: DocumentEditor?
    private var changes: Set<AnyCancellable> = []
    private var editorChanges: AnyCancellable?
    private var chrome: _Chrome?
    private var scheduled = false
    private var alerting = false

    func bind(_ reader: ReaderController) {
        self.reader = reader
        let model = reader.model
        keep(model.objectWillChange.merge(with: model.viewportChanged).sink { [weak self] in self?._schedule() })
        keep(model.showInspector.sink { [weak reader] in reader?._showInspector($0) })
        keep(model.$query.sink { [weak reader] in reader?._setQuery($0) })
        keep(model.findRequested.sink { [weak reader] in reader?._focusSearch() })
    }

    func keep(_ change: AnyCancellable) {
        changes.insert(change)
    }

    func close() {
        changes = []
        editorChanges = nil
    }

    private func _schedule() {
        guard !scheduled else { return }
        scheduled = true
        DispatchQueue.main.async { [weak self] in self?._sync() }
    }

    private func _sync() {
        scheduled = false
        guard let reader else { return }
        let model = reader.model
        reader.content.sync()
        let chrome = _Chrome(title: model.fileName, editing: model.editor != nil, sheet: model.contactSheet)
        if chrome != self.chrome {
            self.chrome = chrome
            reader._syncControls()
        }
        if model.editor !== editor {
            editor = model.editor
            editorChanges = editor.map { editor in
                editor.$mode.combineLatest(editor.$tool).sink { [weak reader, weak editor] mode, tool in
                    reader?._show(mode: mode, marquee: tool === editor?.marquee)
                }
            }
            if let notice = editor?.formFiller.notice {
                _alert(notice.title, notice.message) {}
            }
        }
        if let error = model.lastError {
            _alert(String(localized: "Can't Open PDF"), error) { [weak model] in model?.lastError = nil }
        }
    }

    private func _alert(_ title: String, _ message: String, done: @escaping () -> Void) {
        guard !alerting, let reader else { return }
        alerting = reader._present(title, message) { [weak self] in
            self?.alerting = false
            done()
        }
    }
}

extension ReaderController {
    static let sidebarKey = "PDFEditor.reader.showsSidebar"

    var _canPickMode: Bool {
        model.editor != nil && !model.contactSheet
    }

    func _open(_ document: PDFFileDocument, on presenter: Presenter?) {
        model.open(document.data ?? Data(), name: document.title, on: presenter, document: document, undoManager: document.undoManager)
    }

    func _teardown() {
        binding.close()
        model.close()
    }

    var _infoHint: String {
        isInspectorShown ? String(localized: "Hide the Inspector") : String(localized: "Show the Inspector")
    }

    func menuState(for action: Selector, tag: Int) -> MenuState {
        if let state = navigationState(for: action, tag: tag) ?? viewState(for: action, tag: tag) { return state }
        var state = MenuState(enabled: canPerform(action))
        switch action {
        case #selector(toggleContactSheet(_:)):
            state.checked = model.contactSheet
        case #selector(display(_:)):
            state.checked = model.display.tag == tag
            state.enabled = !model.contactSheet
        case #selector(searchMode(_:)):
            state.checked = model.searchMode.tag == tag
        case #selector(toggleInspectorShown(_:)):
            state.title = isInspectorShown ? String(localized: "Hide Inspector") : String(localized: "Show Inspector")
        case #selector(shape(_:)):
            state.hidden = !ShapeKind(tag: tag).isOffered
        default:
            break
        }
        return state
    }

    func canPerform(_ action: Selector?) -> Bool {
        switch action {
        case #selector(toggleInspectorShown(_:)):
            canToggleInspector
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

    @objc func display(_ sender: Any?) {
        model.display = PageDisplay(tag: MenuSender.tag(of: sender))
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

    @objc func chooseMode(_ sender: Any?) {
        model.editor?.choose(EditorMode(tag: MenuSender.tag(of: sender)))
    }

    @objc func hideTools(_ sender: Any?) {
        model.editor?.choose(nil)
    }

    @objc func toggleInspectorShown(_ sender: Any?) {
        isInspectorShown.toggle()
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
}

struct ToolbarEntry {
    let title: String
    let symbol: String
    let action: Selector

    static var zoomOut: Self {
        Self(title: String(localized: "Zoom Out"), symbol: "minus.magnifyingglass", action: #selector(ReaderController.zoomOut(_:)))
    }

    static var actualSize: Self {
        Self(title: String(localized: "Actual Size"), symbol: "1.magnifyingglass", action: #selector(ReaderController.zoomToActualSize(_:)))
    }

    static var zoomIn: Self {
        Self(title: String(localized: "Zoom In"), symbol: "plus.magnifyingglass", action: #selector(ReaderController.zoomIn(_:)))
    }

    static var contactSheet: Self {
        Self(
            title: String(localized: "Contact Sheet"),
            symbol: "square.grid.2x2",
            action: #selector(ReaderController.toggleContactSheet(_:))
        )
    }

    static var inspector: Self {
        Self(title: String(localized: "Inspector"), symbol: "info", action: #selector(ReaderController.toggleInspectorShown(_:)))
    }

    static var selection: Self {
        Self(
            title: String(localized: "Rectangular Selection"),
            symbol: "square.dashed",
            action: #selector(ReaderController.rectangularSelection(_:))
        )
    }

    func command(key: MenuKey) -> MenuNode {
        .command(title, action, key: key, symbol: symbol)
    }
}
