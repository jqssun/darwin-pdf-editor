#if os(iOS)
import Combine
import UIKit

@MainActor
struct InputState {
    let touch = TouchState()
    let keys = KeyPresses()

    func textChanged() {
        touch.textChanged()
    }

    func toolChanged(_ tool: PageTool) {
        touch.toolChanged(tool)
    }
}

extension DocumentView {
    var scroller: DocumentScrollView? {
        superview as? DocumentScrollView
    }

    var shown: CGRect {
        guard let scroll = scroller else { return bounds }
        return convert(scroll.bounds, from: scroll).intersection(bounds)
    }

    var isOnScreen: Bool {
        guard let state = window?.windowScene?.activationState else { return false }
        return state == .foregroundActive || state == .foregroundInactive
    }

    override var canBecomeFirstResponder: Bool {
        true
    }

    func setUp() {
        isMultipleTouchEnabled = true
        input.touch.attach(self)
    }

    func insertPage(_ page: PageView) {
        insertSubview(page, at: 0)
    }

    var cursor: Cursor {
        input.touch.cursor
    }

    func cursorChanged() {
        input.touch.restyle()
    }

    func _showSelection(on index: Int, tool: PageTool? = nil) {
        guard let view = pages[index], let editor = model?.editor else { return }
        let tool = tool ?? editor.tool
        let shows = tool === editor.pointer || tool === editor.marquee
        view.selection = shows ? editor.doc.page(at: index).map(editor.selectTool.rects(on:)) ?? [] : []
    }

    func hasFocus(in view: UIView) -> Bool {
        view.isFirstResponder || view.subviews.contains { hasFocus(in: $0) }
    }

    func autoscrollTick() {
        input.touch.autoscroll()
    }

    func _zoomStarted() {
        input.touch.selection.hide()
        for item in hosted where item.view is PinchHidden {
            item.view.isHidden = true
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        observe(window, key: [UIWindow.didBecomeKeyNotification, UIWindow.didResignKeyNotification])
        if window != nil {
            becomeFirstResponder()
            NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)
                .sink { [weak self] in self?._keyboardChanged($0) }
                .store(in: &windowChanges)
        }
        windowChanged()
    }

    private func _keyboardChanged(_ note: Notification) {
        let info = note.userInfo
        let duration = info?[UIResponder.keyboardAnimationDurationUserInfoKey] as? TimeInterval ?? 0
        let curve = info?[UIResponder.keyboardAnimationCurveUserInfoKey] as? UInt ?? 0
        UIView.animate(withDuration: duration, delay: 0, options: UIView.AnimationOptions(rawValue: curve << 16)) { [self] in
            if let frame = info?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect { scroller?.avoid(frame) }
            guard let focus = UIResponder.focused as? UIView, focus !== self, focus.isDescendant(of: self) else { return }
            focus.scrollToVisible(focus.bounds)
        }
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        if traitCollection.displayScale != previous?.displayScale { viewportChanged() }
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        input.keys.began(presses) { key in
            magnifier.key(key) || KeyCommand(key).map(handle) == true
        } forward: {
            super.pressesBegan($0, with: event)
        }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        input.keys.ended(presses) { super.pressesEnded($0, with: event) }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        input.keys.ended(presses) { super.pressesCancelled($0, with: event) }
    }

    override func copy(_ sender: Any?) {
        copySelection()
    }

    override func cut(_ sender: Any?) {
        run(.cut)
    }

    override func paste(_ sender: Any?) {
        run(.paste)
    }

    override func pasteAndMatchStyle(_ sender: Any?) {
        run(.pasteAndMatchStyle)
    }

    override func duplicate(_ sender: Any?) {
        run(.duplicate)
    }

    override func delete(_ sender: Any?) {
        run(.delete)
    }

    override func selectAll(_ sender: Any?) {
        run(.selectAll)
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if sender is UIMenuController { return EditMenuItems.handles(action) }
        guard let command = Self.edits[action] else { return super.canPerformAction(action, withSender: sender) }
        return canRun(command)
    }
}
#endif
