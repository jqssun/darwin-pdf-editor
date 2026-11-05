#if os(macOS)
import AppKit

final class KeyBindings: NSResponder {
    private let command: (KeyCommand) -> Bool
    private let text: (String) -> Bool
    private var claimed = false

    private init(command: @escaping (KeyCommand) -> Bool, text: @escaping (String) -> Bool) {
        self.command = command
        self.text = text
        super.init()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    static func claim(
        _ event: NSEvent,
        command: @escaping (KeyCommand) -> Bool,
        text: @escaping (String) -> Bool = { _ in false }
    ) -> Bool {
        let bindings = KeyBindings(command: command, text: text)
        bindings.interpretKeyEvents([event])
        return bindings.claimed
    }

    override func doCommand(by selector: Selector) {
        claimed = KeyCommand(selector).map(command) == true || claimed
    }

    override func insertText(_ string: Any) {
        claimed = (string as? String).map(text) == true || claimed
    }
}

extension KeyCommand {
    init?(_ selector: Selector) {
        guard let key = Self._selectors[selector] else { return nil }
        self = key
    }

    private static let _selectors: [Selector: KeyCommand] = [
        #selector(NSResponder.cancelOperation(_:)): .cancel,
        #selector(NSResponder.insertNewline(_:)): .newline,
        #selector(NSResponder.insertTab(_:)): .tab,
        #selector(NSResponder.insertBacktab(_:)): .backtab,
        #selector(NSControl.performClick(_:)): .press,
        #selector(NSResponder.deleteBackward(_:)): .deleteBackward,
        #selector(NSResponder.deleteForward(_:)): .deleteForward,
        #selector(NSResponder.moveUp(_:)): .move(.up),
        #selector(NSResponder.moveDown(_:)): .move(.down),
        #selector(NSResponder.moveLeft(_:)): .move(.left),
        #selector(NSResponder.moveRight(_:)): .move(.right),
        #selector(NSResponder.moveUpAndModifySelection(_:)): .move(.up, extend: true),
        #selector(NSResponder.moveDownAndModifySelection(_:)): .move(.down, extend: true),
        #selector(NSResponder.moveLeftAndModifySelection(_:)): .move(.left, extend: true),
        #selector(NSResponder.moveRightAndModifySelection(_:)): .move(.right, extend: true),
        #selector(NSResponder.scrollPageUp(_:)): .pageUp,
        #selector(NSResponder.pageUp(_:)): .pageUp,
        #selector(NSResponder.scrollPageDown(_:)): .pageDown,
        #selector(NSResponder.pageDown(_:)): .pageDown,
        #selector(NSResponder.scrollToBeginningOfDocument(_:)): .home,
        #selector(NSResponder.moveToBeginningOfDocument(_:)): .home,
        #selector(NSResponder.scrollToEndOfDocument(_:)): .end,
        #selector(NSResponder.moveToEndOfDocument(_:)): .end
    ]
}

extension KeyModifiers {
    init(_ flags: NSEvent.ModifierFlags) {
        self = []
        if flags.contains(.shift) { insert(.shift) }
        if flags.contains(.control) { insert(.control) }
        if flags.contains(.option) { insert(.option) }
        if flags.contains(.command) { insert(.command) }
    }

    var flags: NSEvent.ModifierFlags {
        var out: NSEvent.ModifierFlags = []
        if contains(.shift) { out.insert(.shift) }
        if contains(.control) { out.insert(.control) }
        if contains(.option) { out.insert(.option) }
        if contains(.command) { out.insert(.command) }
        return out
    }
}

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
            device = .pointer
        case .tabletPoint:
            device = .stylus
            pressure = CGFloat(event.pressure)
        default:
            device = .forceTouch
        }
    }
}
#endif
