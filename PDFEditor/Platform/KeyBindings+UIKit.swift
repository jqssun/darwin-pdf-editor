#if os(iOS)
import UIKit

extension KeyCommand {
    @MainActor
    init?(_ key: UIKey) {
        self.init(input: key.charactersIgnoringModifiers, flags: KeyModifiers(key.modifierFlags))
    }

    @MainActor
    init?(_ command: UIKeyCommand) {
        self.init(input: command.input, flags: KeyModifiers(command.modifierFlags))
    }

    private init?(input: String?, flags: KeyModifiers) {
        guard let row = Self._keys.first(where: { $0.input == input && $0.flags == flags }) else { return nil }
        self = row.command
    }

    fileprivate static let _keys = [
        _Key(UIKeyCommand.inputEscape, [], .cancel),
        _Key("\r", [], .newline),
        _Key("\t", [], .tab),
        _Key(UIKeyCommand.inputDelete, [], .deleteBackward),
        _Key("\u{7F}", [], .deleteForward),
        _Key(UIKeyCommand.inputUpArrow, [], .move(.up)),
        _Key(UIKeyCommand.inputDownArrow, [], .move(.down)),
        _Key(UIKeyCommand.inputLeftArrow, [], .move(.left)),
        _Key(UIKeyCommand.inputRightArrow, [], .move(.right)),
        _Key(UIKeyCommand.inputPageUp, [], .pageUp),
        _Key(UIKeyCommand.inputPageDown, [], .pageDown),
        _Key(UIKeyCommand.inputHome, [], .home),
        _Key(UIKeyCommand.inputEnd, [], .end),
        _Key("\r", .shift, .newline),
        _Key("\t", .shift, .backtab),
        _Key(UIKeyCommand.inputDelete, .shift, .deleteBackward),
        _Key(UIKeyCommand.inputUpArrow, .shift, .move(.up, extend: true)),
        _Key(UIKeyCommand.inputDownArrow, .shift, .move(.down, extend: true)),
        _Key(UIKeyCommand.inputLeftArrow, .shift, .move(.left, extend: true)),
        _Key(UIKeyCommand.inputRightArrow, .shift, .move(.right, extend: true)),
        _Key(UIKeyCommand.inputPageUp, .option, .pageUp),
        _Key(UIKeyCommand.inputPageDown, .option, .pageDown),
        _Key(".", .command, .cancel),
        _Key(UIKeyCommand.inputUpArrow, .command, .home),
        _Key(UIKeyCommand.inputDownArrow, .command, .end)
    ]
}

private struct _Key {
    let input: String
    let flags: KeyModifiers
    let command: KeyCommand

    init(_ input: String, _ flags: KeyModifiers, _ command: KeyCommand) {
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
#endif
