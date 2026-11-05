#if os(macOS)
import AppKit
#else
import UIKit
#endif

final class InkCanvas: PlatformView {
    static let zoom: CGFloat = 3

    var color = PlatformColor.black {
        didSet { needsDisplay = true }
    }

    var onChange: (() -> Void)?
    private(set) var strokes: [[InkPoint]] = []
    private var pressure = InkPressure()
    #if os(macOS)
    var onTrackpadEnd: (() -> Void)?
    private var lastPressure: NSEvent?
    private var trackpad = false
    #else
    private weak var touch: UITouch?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        contentMode = .redraw
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }
    #endif

    var isEmpty: Bool {
        strokes.isEmpty
    }

    func clear() {
        strokes = []
        needsDisplay = true
        onChange?()
    }

    func load(_ signature: InkSignature) {
        let k = min(1, bounds.width / (signature.size.width * Self.zoom), bounds.height / (signature.size.height * Self.zoom)) * Self.zoom
        let dx = (bounds.width - signature.size.width * k) / 2, dy = (bounds.height - signature.size.height * k) / 2
        strokes = signature.paths.map { $0.map { InkPoint(x: $0.x * k + dx, y: $0.y * k + dy, width: $0.width * Self.zoom) } }
        color = signature.color
        onChange?()
    }

    func signature() -> InkSignature? {
        let scaled = strokes.map { $0.map { InkPoint(x: $0.x / Self.zoom, y: $0.y / Self.zoom, width: $0.width / Self.zoom) } }
        return InkSignature(strokes: scaled, color: color)
    }

    private func _begin(_ point: CGPoint, factor: CGFloat) {
        pressure = InkPressure()
        strokes.append([])
        _add(point, factor: factor)
    }

    private func _add(_ point: CGPoint, factor: CGFloat) {
        guard !strokes.isEmpty else { return }
        strokes[strokes.count - 1].append(InkPoint(
            point: point,
            width: pressure.width(SignatureDefaults.width * Self.zoom, factor: factor)
        ))
        needsDisplay = true
    }

    private func _finish() {
        guard !strokes.isEmpty else { return }
        needsDisplay = true
        onChange?()
    }

    #if os(macOS)
    override var acceptsFirstResponder: Bool {
        true
    }

    func setTrackpad(_ on: Bool) {
        guard on != trackpad else { return }
        trackpad = on
        allowedTouchTypes = on ? [.indirect] : []
        if on {
            NSCursor.hide()
            window?.makeFirstResponder(self)
        } else {
            NSCursor.unhide()
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            setTrackpad(false)
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func mouseDown(with event: NSEvent) {
        guard !trackpad else { return }
        _begin(convert(event.locationInWindow, from: nil), factor: _factor(event))
    }

    override func mouseDragged(with event: NSEvent) {
        guard !trackpad else { return }
        _add(convert(event.locationInWindow, from: nil), factor: _factor(event))
    }

    override func mouseUp(with event: NSEvent) {
        guard !trackpad else { return }
        _finish()
    }

    override func pressureChange(with event: NSEvent) {
        lastPressure = event
    }

    private func _factor(_ event: NSEvent) -> CGFloat {
        InkPressure.factor(PointerEvent(event, at: .zero), pressure: lastPressure.map { PointerEvent($0, at: .zero) })
    }

    override func touchesBegan(with event: NSEvent) {
        guard let point = _touch(event) else { return }
        _begin(point, factor: InkPressure.factor(raw: 1))
    }

    override func touchesMoved(with event: NSEvent) {
        guard let point = _touch(event) else { return }
        _add(point, factor: InkPressure.factor(raw: 1))
    }

    override func touchesEnded(with event: NSEvent) {
        _finish()
    }

    override func touchesCancelled(with event: NSEvent) {
        _finish()
    }

    override func keyDown(with event: NSEvent) {
        guard trackpad else { return super.keyDown(with: event) }
        setTrackpad(false)
        onTrackpadEnd?()
    }

    private func _touch(_ event: NSEvent) -> CGPoint? {
        guard trackpad, let touch = event.touches(matching: .touching, in: self).first else { return nil }
        return CGPoint(x: touch.normalizedPosition.x * bounds.width, y: touch.normalizedPosition.y * bounds.height)
    }
    #else

    override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        recognizer.view === self
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard touch == nil, let first = touches.first else { return }
        touch = first
        _begin(_point(first), factor: _factor(first))
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch, touches.contains(touch) else { return }
        for sample in event?.coalescedTouches(for: touch) ?? [touch] {
            _add(_point(sample), factor: _factor(sample))
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch, touches.contains(touch) else { return }
        self.touch = nil
        _finish()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        touchesEnded(touches, with: event)
    }

    private func _point(_ touch: UITouch) -> CGPoint {
        let point = touch.preciseLocation(in: self)
        return CGPoint(x: point.x, y: bounds.height - point.y)
    }

    private func _factor(_ touch: UITouch) -> CGFloat {
        InkPressure.factor(PointerEvent(touch, in: self, event: nil), pressure: nil)
    }
    #endif

    override func draw(_ dirtyRect: CGRect) {
        guard let context = CGContext.current else { return }
        #if os(iOS)
        context.translateBy(x: 0, y: bounds.height)
        context.scaleBy(x: 1, y: -1)
        #endif
        InkSignature.stroke(strokes, color: color, in: context)
    }
}
