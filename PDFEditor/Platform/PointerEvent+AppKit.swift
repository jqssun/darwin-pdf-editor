#if os(macOS)
import AppKit

extension PointerEvent {
    init(_ event: NSEvent, at location: CGPoint) {
        self.init(location: location)
        windowLocation = event.locationInWindow
        native = event
        modifierFlags = KeyModifiers(event.modifierFlags)
        isPressed = NSEvent.pressedMouseButtons & 1 != 0
        if event.type == .pressure {
            device = .forceTouch
            stage = event.stage
            pressure = CGFloat(event.pressure)
            return
        }
        clickCount = [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp].contains(event.type)
            ? event.clickCount : 1
        timestamp = event.timestamp
        switch event.subtype {
        case .mouseEvent:
            device = .mouse
        case .tabletPoint:
            device = .stylus
            pressure = CGFloat(event.pressure)
        default:
            device = .forceTouch
        }
    }
}
#endif
