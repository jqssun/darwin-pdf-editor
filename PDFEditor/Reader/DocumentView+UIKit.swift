#if os(iOS)
import Combine
import UIKit
import UIKit.UIGestureRecognizerSubclass

extension UIView {
    @discardableResult
    func scrollToVisible(_ rect: CGRect) -> Bool {
        let document = sequence(first: superview, next: { $0?.superview }).lazy.compactMap { $0 as? DocumentView }.first
        guard let document, let scroller = document.scroller else { return false }
        scroller.reveal(convert(rect, to: document))
        return true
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
        touch.attach(self)
    }

    func insertPage(_ page: PageView) {
        insertSubview(page, at: 0)
    }

    func cursorChanged() {
        touch.restyle()
    }

    func hasFocus(in view: UIView) -> Bool {
        view.isFirstResponder || view.subviews.contains { hasFocus(in: $0) }
    }

    func autoscrollTick() {
        touch.autoscroll()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        observe(window, key: [UIWindow.didBecomeKeyNotification, UIWindow.didResignKeyNotification])
        if window != nil {
            becomeFirstResponder()
            NotificationCenter.default.publisher(for: UIResponder.keyboardDidChangeFrameNotification)
                .sink { [weak self] in self?._keyboardChanged($0) }
                .store(in: &windowChanges)
        }
        windowChanged()
    }

    private func _keyboardChanged(_ note: Notification) {
        if let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect { scroller?.avoid(frame) }
        guard let focus = UIResponder.focused as? UIView, focus !== self, focus.isDescendant(of: self) else { return }
        focus.scrollToVisible(focus.bounds)
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        if traitCollection.displayScale != previous?.displayScale { viewportChanged() }
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        keys.began(presses) { key in
            magnifier.key(key.charactersIgnoringModifiers, modifiers: KeyModifiers(key.modifierFlags))
                || KeyCommand(key).map(handle) == true
        } forward: {
            super.pressesBegan($0, with: event)
        }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        keys.ended(presses) { super.pressesEnded($0, with: event) }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        keys.ended(presses) { super.pressesCancelled($0, with: event) }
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

@MainActor
final class TouchState: NSObject, UIGestureRecognizerDelegate, UIContextMenuInteractionDelegate, UIPointerInteractionDelegate {
    private static let edge: CGFloat = 32

    private weak var view: DocumentView?
    private let track = _TrackGesture()
    private let hover = UIHoverGestureRecognizer()
    private let press = UILongPressGestureRecognizer()
    let selection = TouchSelection()
    private var pointer: UIPointerInteraction?
    private var menu: UIInteraction?
    private var shown: (nodes: () -> [MenuNode], text: Bool, target: () -> CGRect?)?
    private var tracking = false
    private var handle: Bool?
    private var owner: PageTool?
    private var drag: PointerEvent?
    private var spot = CGPoint.zero
    private var cursor = Cursor.arrow

    func attach(_ view: DocumentView) {
        self.view = view
        selection.attach(view)
        track.addTarget(self, action: #selector(_track(_:)))
        track.decide = { [weak self] in self?._mode($0, $1) }
        track.delegate = self
        hover.addTarget(self, action: #selector(_hovered(_:)))
        press.addTarget(self, action: #selector(_pressed(_:)))
        press.cancelsTouchesInView = false
        press.allowedTouchTypes = [UITouch.TouchType.direct.rawValue as NSNumber]
        press.delegate = self
        [track, hover, press].forEach(view.addGestureRecognizer)
        let pointer = UIPointerInteraction(delegate: self)
        view.addInteraction(pointer)
        view.addInteraction(UIContextMenuInteraction(delegate: self))
        self.pointer = pointer
        if #available(iOS 16, *) {
            let menu = UIEditMenuInteraction(delegate: self)
            view.addInteraction(menu)
            self.menu = menu
        }
    }

    func textChanged() {
        selection.changed()
        if view?.editor?.selectTool.selection == nil { hideMenu() }
    }

    func showMenu() {
        guard selection.touching, let editor = view?.editor, let text = editor.selectTool.selection else { return }
        _present({ ContextMenu.text(text, editor: editor) }, text: true) { [selection] in selection.menuRect() }
    }

    private func _annotationMenu(_ point: CGPoint) {
        guard let view, let editor = view.editor, !editor.pointer.selection.isEmpty else { return }
        let annots = editor.pointer.selection
        let index = editor.pointer.selectedIndex
        _present({ ContextMenu.annotations(annots, editor: editor) }, text: false) { [weak view] in
            guard let view else { return nil }
            guard annots.allSatisfy(TouchAnnotation.movable) else { return CGRect(origin: point, size: .zero) }
            let pad = editor.pointer.outset
            return annots.compactMap { view.viewRect($0.rect, page: index)?.insetBy(dx: -pad, dy: -pad) }.reduce(CGRect.null) { $0.union($1) }
        }
    }

    private func _pageMenu(_ hit: PageHit, at point: CGPoint) {
        guard let editor = view?.editor else { return }
        _present({ ContextMenu.page(hit, editor: editor) }, text: false) { CGRect(origin: point, size: .zero) }
    }

    private func _present(_ nodes: @escaping () -> [MenuNode], text: Bool, target: @escaping () -> CGRect?) {
        guard let view, let rect = target() else { return }
        shown = (nodes, text, target)
        view.becomeFirstResponder()
        if #available(iOS 16, *), let menu = menu as? UIEditMenuInteraction {
            menu.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: CGPoint(x: rect.midX, y: rect.minY)))
        } else {
            EditMenuItems.show(nodes(), in: view, rect: rect)
        }
    }

    func hideMenu() {
        guard let view else { return }
        if #available(iOS 16, *), let menu = menu as? UIEditMenuInteraction {
            menu.dismissMenu()
        } else {
            UIMenuController.shared.hideMenu(from: view)
        }
    }

    func restyle() {
        if let view, [.began, .changed].contains(hover.state) {
            Cursor.current = view.magnifier.isShown ? .invisible : view.editor?.tool.cursor ?? .arrow
        }
        cursor = Cursor.current
        pointer?.invalidate()
    }

    func autoscroll() {
        guard let view, let scroll = view.scroller, var event = drag else { return }
        event.location = view.convert(event.windowLocation, from: nil)
        let visible = scroll.viewport
        let step = CGVector(
            dx: Self._step(event.location.x, visible.minX, visible.maxX),
            dy: Self._step(event.location.y, visible.minY, visible.maxY)
        )
        guard step != .zero else { return }
        let origin = scroll.clip.origin
        scroll.scrollClip(to: CGPoint(x: origin.x + step.dx, y: origin.y + step.dy))
        guard scroll.clip.origin != origin else { return }
        event.location = view.convert(event.windowLocation, from: nil)
        if handle == nil { view.dragTool(event, with: owner) } else { selection.move(to: event) }
    }

    private static func _step(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
        value < low + edge ? value - low - edge : value > high - edge ? value - high + edge : 0
    }

    private func _input(_ type: UITouch.TouchType, in view: DocumentView) {
        guard let editor = view.editor else { return }
        let outset: CGFloat = type != .direct ? 5 : view.traitCollection.userInterfaceIdiom == .pad ? 30 : 15
        guard editor.pointer.outset != outset else { return }
        editor.pointer.outset = outset
        if !editor.pointer.selection.isEmpty { editor.redraw(page: editor.pointer.selectedIndex) }
    }

    private static var _pencilOnly: Bool {
        UserDefaults.standard.bool(forKey: DocumentView.pencilOnlyKey)
    }

    private func _standIn(_ event: PointerEvent) -> PageTool? {
        guard event.isTouch, Self._pencilOnly, let editor = view?.editor, editor.tool.creates else { return nil }
        return editor.pointer
    }

    private func _mode(_ touch: UITouch, _ event: UIEvent) -> _TrackGesture.Mode? {
        handle = nil
        owner = nil
        guard let view, !event.buttonMask.contains(.secondary) else { return nil }
        _input(touch.type, in: view)
        guard touch.type == .direct else { return .pointer }
        let down = PointerEvent(touch, in: view, event: event)
        handle = selection.handle(at: down.location)
        guard handle == nil else { return .grab }
        guard !Self._pencilOnly, let hit = view.hit(down), let editor = view.editor else { return .tap }
        if TouchAnnotation.grabs(hit, editor: editor) {
            owner = editor.pointer
            return .grab
        }
        return editor.tool !== editor.pointer && view.grabs(hit) ? .grab : .tap
    }

    @objc private func _track(_ gesture: _TrackGesture) {
        guard let view, let touch = gesture.touch else { return }
        let event = PointerEvent(touch, in: view, event: gesture.event)
        switch gesture.state {
        case .began:
            tracking = true
            if gesture.mode == .grab, let down = gesture.down {
                _begin(down)
                _drag(event)
            } else {
                _begin(event)
            }
        case .changed:
            for item in gesture.event?.coalescedTouches(for: touch) ?? [touch] {
                _drag(PointerEvent(item, in: view, event: gesture.event))
            }
        case .ended where tracking:
            tracking = false
            _end(event)
        case .ended:
            _tap(gesture.down ?? event, up: event)
        case .cancelled where tracking:
            tracking = false
            _end(event)
        default:
            break
        }
    }

    @objc private func _pressed(_ gesture: UILongPressGestureRecognizer) {
        guard let view else { return }
        var event = PointerEvent(gesture, in: view)
        event.isTouch = true
        switch gesture.state {
        case .began:
            guard let hit = view.hit(event), let editor = view.editor else { return }
            view.claimFocus()
            hideMenu()
            editor.pointer.deselect(editor: editor)
            selection.touching = true
            if let word = editor.selectTool.word(at: hit, editor: editor) { return selection.selectWord(word) }
            editor.selectTool.deactivate(editor: editor)
            _pageMenu(hit, at: event.location)
        case .changed:
            selection.move(to: event)
        case .ended, .cancelled:
            guard view.editor?.selectTool.selection != nil else { return }
            selection.finish()
            showMenu()
        default:
            break
        }
    }

    @objc private func _hovered(_ gesture: UIHoverGestureRecognizer) {
        guard let view else { return }
        switch gesture.state {
        case .began, .changed:
            _hover(PointerEvent(gesture, in: view))
        default:
            if let editor = view.editor { _ = editor.tool.hover(nil, editor: editor) }
        }
    }

    private func _begin(_ event: PointerEvent, with tool: PageTool? = nil) {
        guard let view else { return }
        hideMenu()
        view.claimFocus()
        selection.touching = event.isTouch
        if let handle {
            selection.grab(end: handle)
        } else if let editor = view.editor, owner === editor.pointer, let hit = view.hit(event) {
            editor.pointer.hold(hit, target: TouchAnnotation.annotation(at: hit), editor: editor)
        } else {
            guard view.beginTool(event, with: tool) else { return }
            _hover(event)
        }
        drag = event
        view.startAutoscroll()
    }

    private func _drag(_ event: PointerEvent) {
        guard let view else { return }
        drag = event
        if handle != nil { return selection.move(to: event) }
        guard view.dragTool(event, with: owner) else { return }
        _hover(event)
    }

    private func _end(_ event: PointerEvent, with tool: PageTool? = nil) {
        guard let view else { return }
        view.stopAutoscroll()
        drag = nil
        if handle != nil {
            selection.finish()
            return showMenu()
        }
        guard view.endTool(event, with: tool ?? owner) else { return }
        _hover(event)
        if event.isTouch { showMenu() }
    }

    private func _tap(_ down: PointerEvent, up: PointerEvent) {
        guard let view else { return }
        selection.touching = down.isTouch
        if handle != nil { return showMenu() }
        let tool = _standIn(down)
        guard tool == nil, down.isTouch, let editor = view.editor, let hit = view.hit(down) else {
            if let tool, view.hit(down).map({ view.grabs($0, with: tool) }) == true { view.editor?.use(tool) }
            _begin(down, with: tool)
            _end(up, with: tool)
            return
        }
        view.claimFocus()
        hideMenu()
        let pointer = editor.pointer
        let count = down.clickCount
        let moving = !pointer.selection.isEmpty && pointer.selection.allSatisfy(TouchAnnotation.movable)
        let route = editor.tool === pointer || moving ? .common : editor.tool.route(hit, editor: editor)
        switch route {
        case .common:
            _touched(hit, count: count, editor: editor, actions: editor.tool === pointer)
        case .commonFirst:
            if !_touched(hit, count: count, editor: editor, actions: false) { editor.tool.tap(hit, editor: editor) }
        case .tool:
            pointer.deselect(editor: editor)
            editor.tool.tap(hit, editor: editor)
        }
    }

    @discardableResult
    private func _touched(_ hit: PageHit, count: Int, editor: DocumentEditor, actions: Bool) -> Bool {
        let pointer = editor.pointer
        let text = editor.selectTool
        if count > 1 {
            let found = TouchAnnotation.annotation(at: hit)
            if found?.subtype == "FreeText" {
                pointer.edit(at: hit, editor: editor)
                return true
            }
            guard actions, let found, found.subtype == "Widget", [.checkbox, .radio, .push].contains(found.field.kind) else { return false }
            pointer.tap(hit, target: found, editor: editor)
            return true
        }
        if text.selection != nil {
            if text.contains(hit) { showMenu() } else { text.deactivate(editor: editor) }
            return true
        }
        if !pointer.selection.isEmpty, pointer.selection.allSatisfy(TouchAnnotation.movable) {
            guard pointer.holds(hit), let selected = pointer.selected else {
                pointer.deselect(editor: editor)
                return true
            }
            switch selected.subtype {
            case "FreeText": pointer.edit(at: hit, editor: editor)
            case "Text": pointer.note(selected, editor: editor)
            default: _annotationMenu(hit.event.location)
            }
            return true
        }
        guard let found = TouchAnnotation.annotation(at: hit) else {
            if !pointer.selection.isEmpty {
                pointer.deselect(editor: editor)
                return true
            }
            guard actions else { return false }
            pointer.tap(hit, target: nil, editor: editor)
            return true
        }
        if ["Link", "Widget"].contains(found.subtype), !actions { return false }
        if !pointer.selection.contains(found) { pointer.deselect(editor: editor) }
        switch found.subtype {
        case "Link", "Widget":
            pointer.tap(hit, target: found, editor: editor)
        case "Text":
            pointer.note(found, editor: editor)
        default:
            pointer.select(found, on: hit.index, editor: editor)
            _annotationMenu(hit.event.location)
        }
        return true
    }

    private func _hover(_ event: PointerEvent) {
        guard let view, !event.isTouch else { return }
        let covered = view.hitTest(event.location, with: nil).map(view.isHosted) ?? false
        view.hover(event, covered: covered)
        guard Cursor.current != cursor else { return }
        cursor = Cursor.current
        pointer?.invalidate()
    }

    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let view, let hit = touch.view else { return true }
        return !view.isHosted(hit)
    }

    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        guard gesture === press, let view else { return true }
        var event = PointerEvent(gesture, in: view)
        event.isTouch = true
        guard let editor = view.editor, editor.tool === editor.pointer, selection.handle(at: event.location) == nil,
              !(view.hitTest(event.location, with: nil).map(view.isHosted) ?? false), let hit = view.hit(event) else { return false }
        return !editor.pointer.holds(hit) && editor.links.target(at: hit, editor: editor) == nil
    }

    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        configurationForMenuAtLocation location: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let view, !tracking, !(view.hitTest(location, with: nil).map(view.isHosted) ?? false) else { return nil }
        var event = PointerEvent(location: location)
        event.windowLocation = view.convert(location, to: nil)
        guard track.touch?.type != .direct else { return nil }
        let nodes = view.menu(at: event)
        guard !nodes.isEmpty else { return nil }
        spot = location
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in UIMenu(nodes: nodes) }
    }

    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        previewForHighlightingMenuWithConfiguration configuration: UIContextMenuConfiguration
    ) -> UITargetedPreview? {
        _preview()
    }

    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        previewForDismissingMenuWithConfiguration configuration: UIContextMenuConfiguration
    ) -> UITargetedPreview? {
        _preview()
    }

    private func _preview() -> UITargetedPreview? {
        guard let view else { return nil }
        let parameters = UIPreviewParameters()
        parameters.backgroundColor = .clear
        let mark = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        return UITargetedPreview(view: mark, parameters: parameters, target: UIPreviewTarget(container: view, center: spot))
    }

    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
        Cursor.current.style
    }
}

@available(iOS 16, *)
extension TouchState: @MainActor UIEditMenuInteractionDelegate {
    func editMenuInteraction(
        _ interaction: UIEditMenuInteraction,
        menuFor configuration: UIEditMenuConfiguration,
        suggestedActions: [UIMenuElement]
    ) -> UIMenu? {
        guard let shown, let editor = view?.editor else { return nil }
        guard shown.text, let text = editor.selectTool.selection else { return UIMenu(nodes: shown.nodes()) }
        return UIMenu(children: suggestedActions + [UIMenu(nodes: ContextMenu.marks(text, editor: editor))])
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, targetRectFor configuration: UIEditMenuConfiguration) -> CGRect {
        shown?.target() ?? .null
    }
}

private final class _TrackGesture: UIGestureRecognizer {
    enum Mode {
        case pointer
        case grab
        case tap
    }

    private static let grabSlop: CGFloat = 4
    private static let tapSlop: CGFloat = 10

    var decide: ((UITouch, UIEvent) -> Mode?)?
    private(set) var mode = Mode.tap
    private(set) var touch: UITouch?
    private(set) var event: UIEvent?
    private(set) var down: PointerEvent?
    private var start = CGPoint.zero

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        guard touch == nil, touches.count == 1, let first = touches.first, let mode = decide?(first, event) else {
            if state == .possible { state = .failed } else { touches.forEach { ignore($0, for: event) } }
            return
        }
        touch = first
        self.event = event
        self.mode = mode
        start = first.location(in: nil)
        down = view.map { PointerEvent(first, in: $0, event: event) }
        if mode == .pointer { state = .began }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        guard let touch, touches.contains(touch) else { return }
        self.event = event
        switch state {
        case .began, .changed:
            state = .changed
        case .possible:
            let point = touch.location(in: nil)
            let slop = mode == .grab ? Self.grabSlop : Self.tapSlop
            guard hypot(point.x - start.x, point.y - start.y) > slop else { return }
            state = mode == .grab ? .began : .failed
        default:
            break
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        guard let touch, touches.contains(touch) else { return }
        self.event = event
        state = .ended
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        guard let touch, touches.contains(touch) else { return }
        state = state == .possible ? .failed : .cancelled
    }

    override func reset() {
        super.reset()
        touch = nil
        event = nil
        down = nil
    }
}
#endif
