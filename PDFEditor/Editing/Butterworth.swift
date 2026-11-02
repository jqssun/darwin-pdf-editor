import AppKit

struct Butterworth {
    struct Stage {
        let c0, c1, c2, c3, c4: Double
    }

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

/// pen pressure to stroke width
struct InkPressure {
    private var filter: Butterworth?

    static func factor(_ event: NSEvent, pressure: NSEvent?) -> CGFloat {
        let raw: CGFloat = switch event.subtype {
        case .mouseEvent: 1
        case .tabletPoint: CGFloat(event.pressure)
        default: pressure.map { $0.stage == 0 ? 0 : $0.stage == 1 ? CGFloat($0.pressure) : 1 } ?? 0
        }
        return factor(raw: raw)
    }

    static func factor(raw: CGFloat) -> CGFloat {
        let x = max(0.5, raw * 2.5)
        return x < 2 ? x / 2 : 1.5 - 1 / x
    }

    mutating func width(_ base: CGFloat, factor raw: CGFloat) -> CGFloat {
        if filter == nil {
            var fresh = Butterworth(Butterworth.stylus)
            fresh.prime(raw, count: 9)
            filter = fresh
        }
        return base * (filter?(raw) ?? raw)
    }
}
