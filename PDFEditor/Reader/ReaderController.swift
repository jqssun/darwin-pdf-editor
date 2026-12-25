import Combine
import Foundation

@MainActor
final class ReaderBinding {
    private struct _Chrome: Equatable {
        let title: String
        let editing: Bool
        let sheet: Bool
        let format: Bool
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
        keep(model.showInspector.sink { [weak reader] in reader?._inspect($0) })
        keep(model.showOptions.sink { [weak reader] in reader?._autoFormat($0) })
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
        let chrome = _Chrome(title: model.fileName, editing: model.editor != nil, sheet: model.contactSheet, format: model.showsFormat)
        if chrome != self.chrome {
            self.chrome = chrome
            reader._syncControls()
        }
        if model.editor !== editor {
            editor = model.editor
            editorChanges = editor.map { editor in
                editor.$mode.combineLatest(editor.$showsTools, editor.$tool).sink { [weak reader, weak editor] mode, tools, tool in
                    reader?._show(mode: mode, tools: tools, marquee: tool === editor?.marquee)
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

    func _shows(format: Bool) -> Bool {
        isInspectorShown && model.showsFormat == format
    }

    func _toggle(format: Bool) {
        model.restoreInspector = nil
        if _shows(format: format) { return _showInspector(false) }
        model.showsFormat = format
        _showInspector(true)
    }

    func _inspect(_ shows: Bool) {
        model.restoreInspector = nil
        if shows {
            model.showsFormat = false
            _showInspector(true)
        } else if !model.showsFormat {
            _showInspector(false)
        }
    }

    func _autoFormat(_ shows: Bool) {
        guard !model.compact else { return }
        if shows {
            guard !_shows(format: true) else { return }
            model.restoreInspector = isInspectorShown
            model.showsFormat = true
            _showInspector(true)
        } else if _shows(format: true), let restore = model.restoreInspector {
            model.restoreInspector = nil
            if restore { model.showsFormat = false } else { _showInspector(false) }
        }
    }

    func _open(_ document: PDFFileDocument, on presenter: Presenter?) {
        model.open(document, on: presenter)
    }

    func _teardown() {
        binding.close()
        model.close()
    }

    var _infoHint: String {
        _shows(format: false) ? String(localized: "Hide the Inspector") : String(localized: "Show the Inspector")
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
        case #selector(chooseMode(_:)):
            state.checked = model.editor?.mode.tag == tag
        case #selector(toggleInspectorShown(_:)):
            state.title = _shows(format: false) ? String(localized: "Hide Inspector") : String(localized: "Show Inspector")
        case #selector(toggleFormatShown(_:)):
            state.title = _shows(format: true) ? String(localized: "Hide Format") : String(localized: "Show Format")
            state.hidden = model.compact
        case #selector(toggleTools(_:)):
            state.title = model.editor?.showsTools == false ? String(localized: "Show Tools") : String(localized: "Hide Tools")
        case #selector(shape(_:)):
            state.hidden = !ShapeKind(tag: tag).isOffered
        default:
            break
        }
        return state
    }

    func canPerform(_ action: Selector?) -> Bool {
        switch action {
        case #selector(toggleInspectorShown(_:)), #selector(toggleFormatShown(_:)):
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
        case #selector(chooseMode(_:)), #selector(toggleTools(_:)):
            !model.contactSheet
        case #selector(addBookmark(_:)):
            model.editor?.doc.canBookmark == true && !model.contactSheet
        case #selector(clearForm(_:)):
            model.editor?.session(FormsSession.self).canClear == true
        case #selector(applyRedactions(_:)):
            model.editor?.session(ContentsSession.self).marks.isEmpty == false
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

    @objc func toggleTools(_ sender: Any?) {
        model.editor?.toggleTools()
    }

    @objc func toggleInspectorShown(_ sender: Any?) {
        _toggle(format: false)
    }

    @objc func toggleFormatShown(_ sender: Any?) {
        _toggle(format: true)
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

    static var format: Self {
        Self(title: String(localized: "Format"), symbol: "paintbrush", action: #selector(ReaderController.toggleFormatShown(_:)))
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
