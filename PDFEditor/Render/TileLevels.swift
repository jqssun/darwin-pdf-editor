struct TileLevels {
    private(set) var current: TileLevel?
    private(set) var backdrop: TileLevel?

    mutating func move(to level: TileLevel, currentIsSharp: Bool) {
        guard level != current else { return }
        if currentIsSharp || backdrop == nil {
            backdrop = current
        }
        current = level
        if backdrop == level {
            backdrop = nil
        }
    }

    var kept: Set<TileLevel> {
        Set([current, backdrop].compactMap(\.self))
    }
}
