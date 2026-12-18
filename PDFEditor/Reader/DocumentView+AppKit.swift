#if os(macOS)
import AppKit

struct InputState {
    var lastDrag: NSEvent?

    func textChanged() {}

    func toolChanged(_ tool: PageTool) {}
}

extension DocumentView {
    var scroller: DocumentScrollView? {
        enclosingScrollView as? DocumentScrollView
    }

    var shown: CGRect {
        visibleRect
    }

    var isOnScreen: Bool {
        window?.occlusionState.contains(.visible) == true
    }

    override var isFlipped: Bool {
        true
    }

    override var acceptsFirstResponder: Bool {
        true
    }

    func setUp() {
        wantsLayer = true
        addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self
        ))
        addGestureRecognizer(RotationGesture())
    }

    func insertPage(_ page: PageView) {
        addSubview(page, positioned: .below, relativeTo: nil)
    }

    var cursor: Cursor {
        .current
    }

    func cursorChanged() {
        window?.invalidateCursorRects(for: self)
    }

    func _showSelection(on index: Int, tool: PageTool? = nil) {
        pages[index]?.overlay.marks.needsDisplay = true
    }

    func _zoomStarted() {}

    func hasFocus(in view: NSView) -> Bool {
        (window?.firstResponder as? NSView)?.isDescendant(of: view) == true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.makeFirstResponder(self)
        observe(window, key: [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification])
        if let window {
            NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)
                .filter { [weak window] in $0.object as? NSWindow === window }
                .sink { [weak self] _ in self?.magnifier.show(false) }
                .store(in: &windowChanges)
        }
        windowChanged()
    }

    private func _event(_ event: NSEvent) -> PointerEvent {
        PointerEvent(event, at: convert(event.locationInWindow, from: nil))
    }

    override func mouseDown(with event: NSEvent) {
        claimFocus()
        if magnifier.press(event) { return }
        if event.modifierFlags.contains(.control), let menu = menu(for: event) {
            NSMenu.popUpContextMenu(menu, with: event, for: self)
            return
        }
        guard beginTool(_event(event)) else { return }
        _hover(event)
        _beginAutoscroll(event)
    }

    override func mouseDragged(with event: NSEvent) {
        if magnifier.drag(event) { return }
        input.lastDrag = event
        autoscroll(with: event)
        guard dragTool(_event(event)) else { return }
        _hover(event)
    }

    override func mouseUp(with event: NSEvent) {
        if magnifier.release() { return }
        _endAutoscroll()
        guard endTool(_event(event)) else { return }
        _hover(event)
    }

    override func mouseMoved(with event: NSEvent) {
        _hover(event)
    }

    override func mouseExited(with event: NSEvent) {
        guard let editor = model?.editor else { return }
        _ = editor.tool.hover(nil, editor: editor)
    }

    override func pressureChange(with event: NSEvent) {
        model?.editor?.tool.pressure(_event(event))
    }

    override func magnify(with event: NSEvent) {
        if !magnifier.magnify(event) { super.magnify(with: event) }
    }

    override func keyDown(with event: NSEvent) {
        if magnifier.key(event) { return }
        if KeyBindings.claim(event, command: { self.handle($0) }) { return }
        super.keyDown(with: event)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: restingCursor)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        viewportChanged()
    }

    private func _beginAutoscroll(_ event: NSEvent) {
        input.lastDrag = event
        startAutoscroll()
    }

    func autoscrollTick() {
        guard NSEvent.pressedMouseButtons & 1 != 0, let event = input.lastDrag else { return _endAutoscroll() }
        guard autoscroll(with: event) else { return }
        dragTool(_event(event))
    }

    private func _endAutoscroll() {
        stopAutoscroll()
        input.lastDrag = nil
    }

    private func _hover(_ event: NSEvent) {
        hover(_event(event), covered: _covered(event))?.set()
    }

    private func _covered(_ event: NSEvent) -> Bool {
        guard let superview, let view = hitTest(superview.convert(event.locationInWindow, from: nil)) else { return false }
        return isHosted(view)
    }

    func turnPage(with event: NSEvent) -> Bool {
        guard model?.display != .continuous, event.momentumPhase.isEmpty else { return false }
        switch event.phase {
        case .began:
            // flips at gesture start
            return turnPage(by: CGVector(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY))
        case []:
            let visible = seen
            let delta = event.scrollingDeltaY
            return (delta < 0 ? bounds.maxY - visible.maxY : visible.minY - bounds.minY) <= 1 && turn(by: delta)
        default:
            return false
        }
    }
}

extension DocumentView: NSMenuItemValidation {
    override func menu(for event: NSEvent) -> NSMenu? {
        let nodes = menu(at: _event(event))
        return nodes.isEmpty ? nil : NSMenu(nodes: nodes)
    }

    @objc func copy(_ sender: Any?) {
        copySelection()
    }

    @objc func cut(_ sender: Any?) {
        run(.cut)
    }

    @objc func paste(_ sender: Any?) {
        run(.paste)
    }

    @objc func pasteAsPlainText(_ sender: Any?) {
        run(.pasteAndMatchStyle)
    }

    @objc func duplicate(_ sender: Any?) {
        run(.duplicate)
    }

    @objc func delete(_ sender: Any?) {
        run(.delete)
    }

    @objc override func selectAll(_ sender: Any?) {
        run(.selectAll)
    }

    private var _undo: UndoManager? {
        window?.firstResponder?.undoManager ?? undoManager
    }

    @objc func undo(_ sender: Any?) {
        _undo?.undo()
    }

    @objc func redo(_ sender: Any?) {
        _undo?.redo()
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if let undo = _undo {
            switch menuItem.action {
            case #selector(undo(_:)):
                menuItem.title = undo.undoMenuItemTitle
                return undo.canUndo
            case #selector(redo(_:)):
                menuItem.title = undo.redoMenuItemTitle
                return undo.canRedo
            default:
                break
            }
        }
        guard let action = menuItem.action, let command = Self.edits[action] else { return true }
        return canRun(command)
    }
}
#endif
