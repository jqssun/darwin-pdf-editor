import AppKit

struct Butterworth {
    struct Stage {
        let c0, c1, c2, c3, c4: Double
    }

    static let finger = [
        Stage(c0: 0.04494579, c1: 0.08989158, c2: 0.04494579, c3: 1.2978884, c4: -0.43482938),
        Stage(c0: 0.03125, c1: 0.0625, c2: 0.03125, c3: 1.5553532, c4: -0.71945947)
    ]
    static let stylus = [
        Stage(c0: 0.27983865, c1: 0.27983865, c2: 0.0, c3: 0.39556465, c4: 0.0),
        Stage(c0: 0.125, c1: 0.25, c2: 0.125, c3: 1.0025489, c4: -0.46552432)
    ]

    private let stages: [Stage]
    private var state: [(w1: Double, w2: Double)]

    init(_ stages: [Stage]) {
        self.stages = stages
        state = Array(repeating: (0, 0), count: stages.count)
    }

    mutating func callAsFunction(_ x: Double) -> Double {
        var value = x
        for index in stages.indices {
            let c = stages[index], s = state[index]
            let w = value + c.c3 * s.w1 + c.c4 * s.w2
            value = c.c0 * w + c.c1 * s.w1 + c.c2 * s.w2
            state[index] = (w, s.w1)
        }
        return value
    }

    mutating func prime(_ x: Double, count: Int) {
        for _ in 0 ..< count {
            _ = self(x)
        }
    }
}

struct InkSmoother {
    private var x: Butterworth
    private var y: Butterworth
    private var width: Butterworth
    private var primed = false

    init(stylus: Bool) {
        let stages = stylus ? Butterworth.stylus : Butterworth.finger
        x = Butterworth(stages)
        y = Butterworth(stages)
        width = Butterworth(stages)
    }

    mutating func add(_ point: InkPoint) -> InkPoint {
        if !primed {
            primed = true
            x.prime(point.x, count: 100)
            y.prime(point.y, count: 100)
            width.prime(point.width, count: 10)
        }
        return InkPoint(x: x(point.x), y: y(point.y), width: width(point.width))
    }
}

final class InkCanvas: NSView {
    static let zoom: CGFloat = 3

    var color = NSColor.black {
        didSet { needsDisplay = true }
    }

    var onChange: (() -> Void)?
    var onTrackpadEnd: (() -> Void)?
    private(set) var strokes: [[InkPoint]] = []
    private var smoother = InkSmoother(stylus: false)
    private var last: InkPoint?
    private var pressure: CGFloat = 1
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
        _begin(convert(event.locationInWindow, from: nil), stylus: event.subtype == .tabletPoint, pressure: event.pressure)
    }

    override func mouseDragged(with event: NSEvent) {
        guard !trackpad else { return }
        _add(convert(event.locationInWindow, from: nil), pressure: event.pressure)
    }

    override func mouseUp(with event: NSEvent) {
        guard !trackpad else { return }
        _finish()
    }

    override func pressureChange(with event: NSEvent) {
        pressure = CGFloat(event.pressure)
    }

    override func touchesBegan(with event: NSEvent) {
        guard let point = _touch(event) else { return }
        _begin(point, stylus: false, pressure: 1)
    }

    override func touchesMoved(with event: NSEvent) {
        guard let point = _touch(event) else { return }
        _add(point, pressure: 1)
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

    private func _begin(_ point: CGPoint, stylus: Bool, pressure: Float) {
        smoother = InkSmoother(stylus: stylus)
        self.pressure = CGFloat(pressure)
        strokes.append([])
        _add(point, pressure: pressure)
    }

    private func _add(_ point: CGPoint, pressure: Float) {
        guard !strokes.isEmpty else { return }
        if pressure > 0 {
            self.pressure = CGFloat(pressure)
        }
        let raw = InkPoint(point: point, width: SignatureDefaults.width * Self.zoom * (0.4 + 0.6 * self.pressure))
        last = raw
        strokes[strokes.count - 1].append(smoother.add(raw))
        needsDisplay = true
    }

    /// filter settle on release point
    private func _finish() {
        guard let last, !strokes.isEmpty else { return }
        for _ in 0 ..< 10 {
            strokes[strokes.count - 1].append(smoother.add(last))
        }
        self.last = nil
        needsDisplay = true
        onChange?()
    }
}
