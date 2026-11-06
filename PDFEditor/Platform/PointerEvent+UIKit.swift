#if os(iOS)
import UIKit

extension PointerEvent {
    @MainActor
    init(_ touch: UITouch, in view: UIView, event: UIEvent?) {
        self.init(location: touch.preciseLocation(in: view))
        windowLocation = touch.preciseLocation(in: nil)
        modifierFlags = KeyModifiers(event?.modifierFlags ?? [])
        clickCount = [.began, .ended].contains(touch.phase) ? max(touch.tapCount, 1) : 1
        timestamp = touch.timestamp
        isPressed = ![.ended, .cancelled].contains(touch.phase)
        switch touch.type {
        case .direct:
            device = .finger
        case .pencil:
            device = .stylus
            pressure = touch.maximumPossibleForce > 0 ? touch.force / touch.maximumPossibleForce : 1
        default:
            break
        }
    }

    @MainActor
    init(_ gesture: UIGestureRecognizer, in view: UIView, device: Device = .mouse) {
        self.init(location: gesture.location(in: view))
        windowLocation = gesture.location(in: nil)
        modifierFlags = KeyModifiers(gesture.modifierFlags)
        timestamp = ProcessInfo.processInfo.systemUptime
        self.device = device
    }
}
#endif
