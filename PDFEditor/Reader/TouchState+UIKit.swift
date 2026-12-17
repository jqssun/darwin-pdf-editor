#if os(iOS)
import UIKit
import UIKit.UIGestureRecognizerSubclass

@MainActor
final class TouchState: NSObject, UIGestureRecognizerDelegate, UIContextMenuInteractionDelegate, UIPointerInteractionDelegate {
    private static let edge: CGFloat = 32

    private weak var view: DocumentView?
    private let track = _TrackGesture()
    private let hover = UIHoverGestureRecognizer()
    private let press = UILongPressGestureRecognizer()
    let selection = TouchSelection()
    private(set) lazy var menu = TouchMenu(selection: selection)
    private var pointer: UIPointerInteraction?
    private var drag: PointerEvent?
    private var spot = CGPoint.zero
    private var stylus = false
    private var waits = 0
    private var shorts = 0
    private(set) var cursor = Cursor.arrow

    func attach(_ view: DocumentView) {
        self.view = view
        selection.attach(view)
        menu.attach(view)
        track.addTarget(self, action: #selector(_track(_:)))
        track.decide = { [weak self] in self?._mode($0, $1) }
        track.lock = { [weak view] in view?.scroller?.isScrollEnabled = !$0 }
        track.dropped = { [weak self] in self?.waits += 1 }
        track.delegate = self
        hover.addTarget(self, action: #selector(_hovered(_:)))
        press.addTarget(self, action: #selector(_pressed(_:)))
        press.cancelsTouchesInView = false
        press.allowedTouchTypes = [UITouch.TouchType.direct, .pencil].map { $0.rawValue as NSNumber }
        press.delegate = self
        [track, hover, press].forEach(view.addGestureRecognizer)
        let pointer = UIPointerInteraction(delegate: self)
        view.addInteraction(pointer)
        view.addInteraction(UIContextMenuInteraction(delegate: self))
        self.pointer = pointer
    }

    func textChanged() {
        selection.changed()
        if view?.editor?.selectTool.selection == nil { menu.hide() }
    }

    func toolChanged(_ tool: PageTool) {
        stylus = false
        _scroll(tool)
    }

    private func _scroll(_ tool: PageTool) {
        guard let pan = view?.scroller?.panGestureRecognizer else { return }
        let two = tool is ActionTool && !stylus
        pan.minimumNumberOfTouches = two ? 2 : 1
        pan.maximumNumberOfTouches = two ? 2 : Int(UInt32.max)
        let types: [UITouch.TouchType] = tool is InkTool ? [.direct] : [.direct, .pencil]
        pan.allowedTouchTypes = types.map { $0.rawValue as NSNumber }
    }

    func restyle() {
        if let view, [.began, .changed].contains(hover.state) {
            cursor = view.restingCursor
        }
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
        if _handle || [.began, .changed].contains(press.state) { selection.move(to: event) } else { view.dragTool(event, with: _owner) }
    }

    private static func _step(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
        value < low + edge ? value - low - edge : value > high - edge ? value - high + edge : 0
    }

    private static func _common(_ editor: DocumentEditor) -> Bool {
        editor.tool === editor.pointer || editor.tool is StampTool
    }

    private var _handle: Bool {
        if case .handle = track.mode { true } else { false }
    }

    private var _owner: PageTool? {
        if case .annotation = track.mode { view?.editor?.pointer } else { nil }
    }

    private func _covered(_ point: CGPoint) -> Bool {
        guard let view else { return false }
        return view.hitTest(point, with: nil).map(view.isHosted) ?? false
    }

    private func _input(_ touch: UITouch, in view: DocumentView) {
        guard let editor = view.editor else { return }
        let chrome = SelectionChrome(finger: touch.type == .direct, idiom: view.traitCollection.userInterfaceIdiom)
        guard editor.pointer.chrome.outset != chrome.outset else { return }
        editor.pointer.chrome = chrome
        if !editor.pointer.selection.isEmpty { editor.preview(page: editor.pointer.selectedIndex) }
    }

    private func _mode(_ touch: UITouch, _ event: UIEvent) -> (mode: _TrackGesture.Mode, locks: Bool)? {
        guard let view, let editor = view.editor, !event.buttonMask.contains(.secondary) else { return nil }
        _input(touch, in: view)
        guard touch.type != .indirectPointer else { return (.pointer, false) }
        let pencil = touch.type == .pencil
        let acting = editor.tool is ActionTool
        if acting, pencil, !stylus {
            stylus = true
            _scroll(editor.tool)
        }
        if pencil, editor.tool is InkTool, let scroll = view.scroller, scroll.isDecelerating {
            scroll.setContentOffset(scroll.contentOffset, animated: false)
        }
        let down = PointerEvent(touch, in: view, event: event)
        if let end = selection.handle(at: down.location) { return (.handle(end: end), true) }
        let locks = acting && pencil
        guard let hit = view.hit(down) else { return (.tap(nil), locks) }
        let contact = TouchHit(hit, acts: !acting || pencil || !stylus, editor: editor)
        if TouchAnnotation.grabs(contact, editor: editor) { return (.annotation(contact), true) }
        let grabs = !editor.pointing && contact.acts && editor.tool.grabs(hit, editor: editor)
        return (grabs ? .tool(contact) : .tap(contact), locks)
    }

    @objc private func _track(_ gesture: _TrackGesture) {
        guard let view, let touch = gesture.touch else { return }
        let event = PointerEvent(touch, in: view, event: gesture.event)
        switch gesture.state {
        case .began:
            if gesture.mode?.grabs == true, let down = gesture.down {
                _begin(down)
                _drag([event])
            } else {
                _begin(event)
            }
        case .changed:
            _drag((gesture.event?.coalescedTouches(for: touch) ?? [touch]).map { PointerEvent($0, in: view, event: gesture.event) })
        case .ended where gesture.tapped:
            _tap(event)
        case .ended, .cancelled:
            _end(event)
        default:
            break
        }
    }

    @objc private func _pressed(_ gesture: UILongPressGestureRecognizer) {
        guard let view, let editor = view.editor, Self._common(editor) else { return }
        let event = PointerEvent(gesture, in: view, device: .finger)
        switch gesture.state {
        case .began:
            guard let hit = view.hit(event) else { return }
            view.claimFocus()
            menu.hide()
            selection.touching = true
            let word = editor.selectTool.word(at: hit, editor: editor)
            if editor.selectTool.selection == nil {
                editor.pointer.deselect(editor: editor)
                guard word != nil else { return menu.page(hit, at: event.location) }
            }
            guard let word else { return }
            selection.selectWord(word)
            drag = event
            view.startAutoscroll()
        case .changed:
            drag = event
            selection.move(to: event)
        case .ended, .cancelled:
            view.stopAutoscroll()
            drag = nil
            guard editor.selectTool.selection != nil else { return }
            selection.finish()
            menu.text()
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

    private func _begin(_ event: PointerEvent) {
        guard let view else { return }
        menu.hide()
        view.claimFocus()
        selection.touching = event.device != .mouse
        switch track.mode {
        case let .handle(end):
            selection.grab(end: end)
        case let .annotation(contact):
            guard let editor = view.editor else { return }
            editor.pointer.hold(contact.hit, target: contact.target, editor: editor)
        case let .tool(contact):
            guard let editor = view.editor else { return }
            editor.tool.begin(contact.hit, editor: editor)
        default:
            guard view.beginTool(event) else { return }
            _hover(event)
        }
        drag = event
        view.startAutoscroll()
    }

    private func _drag(_ events: [PointerEvent]) {
        guard let view, let event = events.last else { return }
        drag = event
        if _handle { return selection.move(to: event) }
        guard view.dragTool(events, with: _owner) else { return }
        _hover(event)
    }

    private func _end(_ event: PointerEvent) {
        guard let view else { return }
        view.stopAutoscroll()
        drag = nil
        if _handle {
            selection.finish()
            return menu.text()
        }
        guard view.endTool(event, with: _owner), let editor = view.editor else { return }
        _hover(event)
        guard event.device != .mouse else { return }
        if _owner != nil, !editor.pointer.selection.isEmpty { return menu.annotations(at: event.location) }
        menu.text()
    }

    private func _tap(_ event: PointerEvent) {
        guard let view else { return }
        waits += 1
        if event.clickCount == 2 { shorts += 1 }
        selection.touching = true
        if _handle { return menu.text() }
        view.claimFocus()
        let shown = menu.isShown
        menu.hide()
        let contact: TouchHit? = switch track.mode {
        case let .tap(contact): contact
        case let .annotation(contact), let .tool(contact): contact
        default: nil
        }
        guard let contact, let editor = view.editor else { return }
        TouchRouter(editor: editor, menu: menu, shown: shown, later: _later).tap(contact)
    }

    private func _later(_ kind: Deferral, _ action: @escaping () -> Void) {
        let mark = kind == .tapWait ? waits : shorts
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: kind == .tapWait ? 300_000_000 : 250_000_000)
            guard let self, mark == (kind == .tapWait ? waits : shorts) else { return }
            action()
        }
    }

    private func _hover(_ event: PointerEvent) {
        guard let view, event.device == .mouse,
              let next = view.hover(event, covered: _covered(event.location)), next != cursor else { return }
        cursor = next
        pointer?.invalidate()
    }

    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let view, let hit = touch.view else { return true }
        return !view.isHosted(hit)
    }

    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        guard gesture === press, let view else { return true }
        guard let editor = view.editor else { return false }
        if editor.tool is WaitingTool { return true }
        let event = PointerEvent(gesture, in: view, device: .finger)
        guard Self._common(editor), !TouchAnnotation.moves(editor.pointer.selection),
              selection.handle(at: event.location) == nil, !_covered(event.location) else { return false }
        return view.hit(event) != nil
    }

    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        configurationForMenuAtLocation location: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let view, ![.began, .changed].contains(track.state), track.input == .indirectPointer, !_covered(location) else {
            return nil
        }
        var event = PointerEvent(location: location)
        event.windowLocation = view.convert(location, to: nil)
        let nodes = view.menu(at: event)
        guard !nodes.isEmpty else { return nil }
        spot = location
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in UIMenu(nodes: nodes, from: view) }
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

    func pointerInteraction(
        _ interaction: UIPointerInteraction,
        regionFor request: UIPointerRegionRequest,
        defaultRegion: UIPointerRegion
    ) -> UIPointerRegion? {
        UIPointerRegion(rect: defaultRegion.rect, identifier: cursor)
    }

    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
        (region.identifier as? Cursor)?.style
    }
}

private final class _TrackGesture: UIGestureRecognizer {
    enum Mode {
        case pointer
        case tap(TouchHit?)
        case handle(end: Bool)
        case annotation(TouchHit)
        case tool(TouchHit)

        var grabs: Bool {
            switch self {
            case .pointer, .tap: false
            case .handle, .annotation, .tool: true
            }
        }
    }

    private static let grabSlop: CGFloat = 4
    private static let tapSlop: CGFloat = 10

    var decide: ((UITouch, UIEvent) -> (mode: Mode, locks: Bool)?)?
    var lock: ((Bool) -> Void)?
    var dropped: (() -> Void)?
    private(set) var input = UITouch.TouchType.direct
    private(set) var mode: Mode?
    private(set) var touch: UITouch?
    private(set) var event: UIEvent?
    private(set) var down: PointerEvent?
    private(set) var tapped = false
    private var start = CGPoint.zero
    private var locked = false

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        if let first = touches.first { input = first.type }
        guard touch == nil, touches.count == 1, let first = touches.first, let (mode, locks) = decide?(first, event) else {
            if state == .possible { state = .failed } else { touches.forEach { ignore($0, for: event) } }
            return
        }
        touch = first
        self.event = event
        self.mode = mode
        start = first.location(in: nil)
        down = view.map { PointerEvent(first, in: $0, event: event) }
        locked = locks
        if case .pointer = mode { state = .began } else if locks { lock?(true) }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        guard let touch, touches.contains(touch) else { return }
        self.event = event
        switch state {
        case .began, .changed:
            state = .changed
        case .possible:
            let grabs = mode?.grabs == true
            let point = touch.location(in: nil)
            guard hypot(point.x - start.x, point.y - start.y) > (grabs ? Self.grabSlop : Self.tapSlop) else { return }
            state = grabs ? .began : .failed
            if !grabs { dropped?() }
        default:
            break
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        guard let touch, touches.contains(touch) else { return }
        self.event = event
        tapped = state == .possible
        state = .ended
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        guard let touch, touches.contains(touch) else { return }
        if state == .possible { dropped?() }
        state = state == .possible ? .failed : .cancelled
    }

    override func reset() {
        super.reset()
        if locked { lock?(false) }
        locked = false
        mode = nil
        touch = nil
        event = nil
        down = nil
        tapped = false
    }
}
#endif
