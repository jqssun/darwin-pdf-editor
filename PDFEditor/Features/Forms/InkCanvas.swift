import AppKit

final class InkCanvas: NSView {
    static let zoom: CGFloat = 3

    var color = NSColor.black {
        didSet { needsDisplay = true }
    }

    var onChange: (() -> Void)?
    var onTrackpadEnd: (() -> Void)?
    private(set) var strokes: [[InkPoint]] = []
    private var pressure = InkPressure()
    private var lastPressure: NSEvent?
    private var trackpad = false

    override var acceptsFirstResponder: Bool {
        true
    }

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

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        InkSignature.stroke(strokes, color: color, in: context)
    }

    override func mouseDown(with event: NSEvent) {
        guard !trackpad else { return }
        _begin(convert(event.locationInWindow, from: nil), factor: InkPressure.factor(event, pressure: lastPressure))
    }

    override func mouseDragged(with event: NSEvent) {
        guard !trackpad else { return }
        _add(convert(event.locationInWindow, from: nil), factor: InkPressure.factor(event, pressure: lastPressure))
    }

    override func mouseUp(with event: NSEvent) {
        guard !trackpad else { return }
        _finish()
    }

    override func pressureChange(with event: NSEvent) {
        lastPressure = event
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
}
