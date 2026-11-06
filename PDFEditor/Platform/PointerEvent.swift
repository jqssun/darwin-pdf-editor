import CoreGraphics
import Foundation
#if os(macOS)
import AppKit
#endif

struct PointerEvent {
    enum Device {
        case mouse
        case finger
        case stylus
        case forceTouch
    }

    var location: CGPoint
    var windowLocation = CGPoint.zero
    var modifierFlags: KeyModifiers = []
    var clickCount = 1
    var timestamp: TimeInterval = 0
    var device = Device.mouse
    var pressure: CGFloat = 1
    var stage = 0
    var isPressed = false
    #if os(macOS)
    var native: NSEvent?
    #endif

    var isTouch: Bool {
        device == .finger
    }
}
