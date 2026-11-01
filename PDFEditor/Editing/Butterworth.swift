import Foundation

struct Butterworth {
    struct Stage {
        let c0, c1, c2, c3, c4: Double
    }

    static let finger = [
        Stage(c0: 0.04494579, c1: 0.08989158, c2: 0.04494579, c3: 1.2978884, c4: -0.43482938),
        Stage(c0: 0.03125, c1: 0.0625, c2: 0.03125, c3: 1.5553532, c4: -0.71945947)
    ]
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
