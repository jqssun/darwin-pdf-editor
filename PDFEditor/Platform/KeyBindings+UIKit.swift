#if os(iOS)
import UIKit

extension KeyCommand {
    @MainActor
    init?(_ key: UIKey) {
        let flags = KeyModifiers(key.modifierFlags)
        guard let row = Self._keys.first(where: { $0.code == key.keyCode && $0.flags == flags }) else { return nil }
        self = row.command
    }

    @MainActor
    init?(_ command: UIKeyCommand) {
        let flags = KeyModifiers(command.modifierFlags)
        guard let row = Self._keys.first(where: { $0.input == command.input && $0.flags == flags }) else { return nil }
        self = row.command
    }

    fileprivate static let _keys = [
        _Key(.keyboardEscape, UIKeyCommand.inputEscape, [], .cancel),
        _Key(.keyboardReturnOrEnter, "\r", [], .newline),
        _Key(.keypadEnter, "\r", [], .newline),
        _Key(.keyboardTab, "\t", [], .tab),
        _Key(.keyboardDeleteOrBackspace, UIKeyCommand.inputDelete, [], .deleteBackward),
        _Key(.keyboardDeleteForward, "\u{7F}", [], .deleteForward),
        _Key(.keyboardUpArrow, UIKeyCommand.inputUpArrow, [], .move(.up)),
        _Key(.keyboardDownArrow, UIKeyCommand.inputDownArrow, [], .move(.down)),
        _Key(.keyboardLeftArrow, UIKeyCommand.inputLeftArrow, [], .move(.left)),
        _Key(.keyboardRightArrow, UIKeyCommand.inputRightArrow, [], .move(.right)),
        _Key(.keyboardPageUp, UIKeyCommand.inputPageUp, [], .pageUp),
        _Key(.keyboardPageDown, UIKeyCommand.inputPageDown, [], .pageDown),
        _Key(.keyboardHome, UIKeyCommand.inputHome, [], .home),
        _Key(.keyboardEnd, UIKeyCommand.inputEnd, [], .end),
        _Key(.keyboardReturnOrEnter, "\r", .shift, .newline),
        _Key(.keypadEnter, "\r", .shift, .newline),
        _Key(.keyboardTab, "\t", .shift, .backtab),
        _Key(.keyboardDeleteOrBackspace, UIKeyCommand.inputDelete, .shift, .deleteBackward),
        _Key(.keyboardUpArrow, UIKeyCommand.inputUpArrow, .shift, .move(.up, extend: true)),
        _Key(.keyboardDownArrow, UIKeyCommand.inputDownArrow, .shift, .move(.down, extend: true)),
        _Key(.keyboardLeftArrow, UIKeyCommand.inputLeftArrow, .shift, .move(.left, extend: true)),
        _Key(.keyboardRightArrow, UIKeyCommand.inputRightArrow, .shift, .move(.right, extend: true)),
        _Key(.keyboardPageUp, UIKeyCommand.inputPageUp, .option, .pageUp),
        _Key(.keyboardPageDown, UIKeyCommand.inputPageDown, .option, .pageDown),
        _Key(.keyboardPeriod, ".", .command, .cancel),
        _Key(.keyboardUpArrow, UIKeyCommand.inputUpArrow, .command, .home),
        _Key(.keyboardDownArrow, UIKeyCommand.inputDownArrow, .command, .end)
    ]
}

private struct _Key {
    let code: UIKeyboardHIDUsage
    let input: String
    let flags: KeyModifiers
    let command: KeyCommand

    init(_ code: UIKeyboardHIDUsage, _ input: String, _ flags: KeyModifiers, _ command: KeyCommand) {
        self.code = code
        self.input = input
        self.flags = flags
        self.command = command
    }
}

extension UIKeyCommand {
    convenience init?(_ key: KeyCommand, action: Selector) {
        guard let row = KeyCommand._keys.first(where: { $0.command == key }) else { return nil }
        self.init(input: row.input, modifierFlags: row.flags.flags, action: action)
        wantsPriorityOverSystemBehavior = true
    }
}

@MainActor
final class KeyPresses {
    private var claimed: Set<UIPress> = []

    func began(_ presses: Set<UIPress>, claim: (UIKey) -> Bool, forward: (Set<UIPress>) -> Void) {
        let mine = presses.filter { $0.key.map(claim) ?? false }
        claimed.formUnion(mine)
        let rest = presses.subtracting(mine)
        if !rest.isEmpty { forward(rest) }
    }

    func ended(_ presses: Set<UIPress>, forward: (Set<UIPress>) -> Void) {
        let rest = presses.subtracting(claimed)
        claimed.subtract(presses)
        if !rest.isEmpty { forward(rest) }
    }
}

extension KeyModifiers {
    init(_ flags: UIKeyModifierFlags) {
        self = []
        if flags.contains(.shift) { insert(.shift) }
        if flags.contains(.control) { insert(.control) }
        if flags.contains(.alternate) { insert(.option) }
        if flags.contains(.command) { insert(.command) }
    }

    var flags: UIKeyModifierFlags {
        var out: UIKeyModifierFlags = []
        if contains(.shift) { out.insert(.shift) }
        if contains(.control) { out.insert(.control) }
        if contains(.option) { out.insert(.alternate) }
        if contains(.command) { out.insert(.command) }
        return out
    }
}

extension PointerEvent {
    @MainActor
    init(_ touch: UITouch, in view: UIView, event: UIEvent?) {
        self.init(location: touch.preciseLocation(in: view))
        windowLocation = touch.preciseLocation(in: nil)
        modifierFlags = KeyModifiers(event?.modifierFlags ?? [])
        clickCount = [.began, .ended].contains(touch.phase) ? max(touch.tapCount, 1) : 1
        timestamp = touch.timestamp
        isPressed = ![.ended, .cancelled].contains(touch.phase)
        isTouch = touch.type == .direct
        if touch.type == .pencil {
            device = .stylus
            pressure = touch.maximumPossibleForce > 0 ? touch.force / touch.maximumPossibleForce : 1
        }
    }

    @MainActor
    init(_ gesture: UIGestureRecognizer, in view: UIView) {
        self.init(location: gesture.location(in: view))
        windowLocation = gesture.location(in: nil)
        modifierFlags = KeyModifiers(gesture.modifierFlags)
        timestamp = ProcessInfo.processInfo.systemUptime
    }
}
#endif
