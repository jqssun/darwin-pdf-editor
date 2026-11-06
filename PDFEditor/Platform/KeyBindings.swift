struct KeyModifiers: OptionSet, Hashable, Sendable {
    let rawValue: Int

    static let shift = KeyModifiers(rawValue: 1 << 0)
    static let control = KeyModifiers(rawValue: 1 << 1)
    static let option = KeyModifiers(rawValue: 1 << 2)
    static let command = KeyModifiers(rawValue: 1 << 3)
}

enum KeyCommand: Hashable {
    enum Direction {
        case up
        case down
        case left
        case right
    }

    case cancel
    case newline
    case tab
    case backtab
    case press
    case deleteBackward
    case deleteForward
    case move(Direction, extend: Bool = false)
    case pageUp
    case pageDown
    case home
    case end
}
