#if os(macOS)
import AppKit
#else
import UIKit
#endif

@MainActor
final class AlignmentGuides {
    private struct Guide {
        let window: CGFloat
        let page: CGFloat
    }

    private struct Velocity {
        private var last = Double.greatestFiniteMagnitude
        private var speed: Double?

        var value: Double {
            speed ?? 0
        }

        mutating func reset() {
            last = .greatestFiniteMagnitude
            speed = nil
        }

        mutating func add(_ delta: Double, at time: Double) {
            let gap = time - last
            if gap > 0.2 {
                reset()
            } else if gap > 0 {
                if delta != 0, delta.sign != (speed ?? .nan).sign { reset() }
                guard gap >= 0.002 else { return }
                speed = speed.map { 0.2 * delta / gap + 0.8 * $0 } ?? delta / gap
            }
            last = time
        }
    }

    private struct Axis {
        var guides: [Guide] = []
        var velocity = Velocity()
        var matched = false
        var matchedLast = false
        var alignable = false
        var last: CGFloat?
        var travel: CGFloat = 0
        var line: CGFloat?
    }

    private static let reach: CGFloat = 5
    private static let color = CGColor(srgbRed: 238 / 255, green: 202 / 255, blue: 0, alpha: 1)

    let page: Page
    var rerun: (() -> Void)?
    private let index: Int
    private let center: CGPoint
    private let swapped: Bool
    private weak var host: PageHosting?
    private var axes = [Axis(), Axis()]
    private var first = CGPoint.zero
    private var location = CGPoint.zero
    private var time: TimeInterval = 0
    private var movedAt: TimeInterval = 0
    private var flags: KeyModifiers = []
    private var started = false
    private var moved = false
    private var mouse = false
    private var pending = false
    private var periodic = false
    private var timer: Timer?
    #if os(iOS)
    private let haptic: UIFeedbackGenerator
    #endif

    init?(_ selection: [Annot], on page: Page, index: Int, host: PageHosting, among: (Annot) -> Bool) {
        let union = selection.reduce(CGRect.null) { $0.union($1.rect) }
        guard !union.isNull else { return nil }
        center = CGPoint(x: union.midX, y: union.midY)
        guard center != .zero else { return nil }
        self.page = page
        self.index = index
        self.host = host
        swapped = page.rotation % 180 != 0
        for annot in page.annots where among(annot) && !selection.contains(annot) {
            let box = annot.rect
            guard !box.isEmpty, [box.minX, box.minY, box.width, box.height].allSatisfy(\.isFinite) else { continue }
            let mid = CGPoint(x: box.midX, y: box.midY)
            guard let spot = host.windowPoint(mid, on: index) else { continue }
            axes[0].guides.append(Guide(window: spot.x, page: swapped ? mid.y : mid.x))
            axes[1].guides.append(Guide(window: spot.y, page: swapped ? mid.x : mid.y))
        }
        guard !axes[0].guides.isEmpty else { return nil }
        #if os(iOS)
        if #available(iOS 17.5, *), let view = host as? UIView {
            haptic = UICanvasFeedbackGenerator(view: view)
        } else {
            haptic = UIImpactFeedbackGenerator(style: .light)
        }
        haptic.prepare()
        #endif
    }

    func snap(_ point: CGPoint, event: PointerEvent) -> CGPoint {
        guard first != .zero else {
            first = point
            return point
        }
        if periodic {
            _update(location, at: time, flags: flags)
        } else {
            mouse = true
            _update(event.windowLocation, at: event.timestamp, flags: event.modifierFlags)
        }
        let raw = CGPoint(x: center.x + point.x - first.x, y: center.y + point.y - first.y)
        guard let spot = host?.windowPoint(raw, on: index) else { return point }
        var point = point
        for (axis, value) in [spot.x, spot.y].enumerated() {
            axes[axis].line = nil
            guard axes[axis].alignable, let best = axes[axis].guides
                .filter({ abs($0.window - value) <= Self.reach })
                .min(by: { abs($0.window - value) < abs($1.window - value) }) else { continue }
            _match(axis, best.window, delta: best.window - value)
            if _alongX(axis) {
                point.x += best.page - raw.x
            } else {
                point.y += best.page - raw.y
            }
            axes[axis].line = best.page
        }
        return point
    }

    func stop() {
        _disarm()
        rerun = nil
    }

    func draw(on page: Page, zoom: CGFloat, in context: CGContext) {
        guard page == self.page else { return }
        let crop = page.cropBox
        let half = 0.5 / zoom
        context.setFillColor(Self.color)
        for (axis, state) in axes.enumerated() {
            guard let value = state.line else { continue }
            let band = _alongX(axis)
                ? CGRect(x: value - half, y: crop.minY, width: 2 * half, height: crop.height)
                : CGRect(x: crop.minX, y: value - half, width: crop.width, height: 2 * half)
            let device = context.convertToDeviceSpace(band)
            context.fill(context.convertToUserSpace(CGRect(
                x: device.minX.rounded(),
                y: device.minY.rounded(),
                width: device.width.rounded(),
                height: device.height.rounded()
            )))
        }
    }

    private func _alongX(_ axis: Int) -> Bool {
        (axis == 0) != swapped
    }

    private func _update(_ spot: CGPoint, at now: TimeInterval, flags keys: KeyModifiers) {
        let dx = spot.x - location.x, dy = spot.y - location.y
        let changed = spot != location
        location = spot
        time = now
        flags = keys
        if dx != 0 || dy != 0 { movedAt = now }
        axes[0].travel += abs(dx)
        axes[1].travel += abs(dy)
        if started, !moved, changed { moved = true }
        started = true
        axes[0].velocity.add(dx, at: now)
        axes[1].velocity.add(dy, at: now)
        let allowed = !keys.contains(.command)
        for axis in axes.indices {
            axes[axis].matchedLast = axes[axis].matched
            axes[axis].matched = false
            axes[axis].alignable = mouse && allowed && (axes[axis].matchedLast || abs(axes[axis].velocity.value) < 150)
            if !axes[axis].matchedLast { axes[axis].last = nil }
        }
        if moved, allowed {
            if changed { _arm() }
        } else {
            _disarm()
        }
    }

    private func _match(_ axis: Int, _ guide: CGFloat, delta: CGFloat) {
        var state = axes[axis]
        let already = state.matched
        state.matched = true
        let shifted = state.travel > 1e-4 || state.matchedLast && !already && abs(delta) > 1e-4
        let fresh = !state.matchedLast || abs(guide - (state.last ?? .infinity)) >= 1.5
        if shifted, fresh {
            state.travel = 0
            if !pending { _tap() }
        }
        state.last = guide
        axes[axis] = state
    }

    private func _tap() {
        pending = true
        let tap = Timer(timeInterval: time - movedAt < 0.02 ? 0.02 : 0, repeats: false) { [self] _ in
            MainActor.assumeIsolated {
                pending = false
                _haptic()
            }
        }
        RunLoop.main.add(tap, forMode: .common)
    }

    private func _haptic() {
        #if os(macOS)
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        #else
        if #available(iOS 17.5, *), let canvas = haptic as? UICanvasFeedbackGenerator, let view = host as? UIView {
            canvas.alignmentOccurred(at: view.convert(location, from: nil))
        } else {
            (haptic as? UIImpactFeedbackGenerator)?.impactOccurred()
        }
        #endif
    }

    private func _arm() {
        timer?.invalidate()
        let next = Timer(timeInterval: 0.05, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?._fire() }
        }
        RunLoop.main.add(next, forMode: .common)
        timer = next
    }

    private func _disarm() {
        timer?.invalidate()
        timer = nil
    }

    private func _fire() {
        axes[0].velocity.reset()
        axes[1].velocity.reset()
        time = ProcessInfo.processInfo.systemUptime
        _disarm()
        guard started, !flags.contains(.command) else { return }
        periodic = true
        rerun?()
        periodic = false
    }
}
