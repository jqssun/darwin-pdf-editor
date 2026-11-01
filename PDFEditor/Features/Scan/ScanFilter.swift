import Foundation

enum ColorFilter: Int, CaseIterable, Identifiable {
    case none
    case blackAndWhite
    case colorScan

    var id: Self {
        self
    }
}

enum ScanFilter {
    static func apply(_ filter: ColorFilter, to bitmap: ScanBitmap) -> ScanBitmap? {
        switch filter {
        case .none:
            return bitmap
        case .blackAndWhite:
            guard var gray = bitmap.gray, let levels = _Levels(gray) else { return nil }
            levels.stretch(&gray)
            return gray
        case .colorScan:
            guard !bitmap.isGray else { return bitmap }
            guard let gray = bitmap.gray, let levels = _Levels(gray) else { return nil }
            var color = bitmap
            levels.stretch(&color)
            return color
        }
    }

    static func trap(_ value: Float, _ low: Float, _ high: Float) -> Float {
        let t = (value - low) / (high - low)
        if t <= 1, t >= 0 { return t }
        return t > 1 ? 1 : 0
    }
}

private struct _Stat {
    var black: Float = 0
    var blackConf: Float = 0
    var white: Float = 0
    var whiteConf: Float = 0
    var left: Float = 0
    var right: Float = 0
    var peak: Float = 0
    var peakLeft: Float = 0
    var peakRight: Float = 0
}

private struct _Fuzzy {
    var value: Float
    var conf: Float

    static func merge(_ items: [_Fuzzy]) -> _Fuzzy {
        var sum: Float = 0, weight: Float = 0, any: Float = 0
        for item in items {
            sum = item.value * item.conf + sum
            weight += item.conf
            any = Float(Double(item.conf) * (1 - Double(any)) + Double(any))
        }
        let total = Float(Double(weight) + 1e-6)
        let mean = sum / total
        var spread: Float = 0
        for item in items {
            spread = (item.value - mean) * (item.value - mean) * item.conf + spread
        }
        return _Fuzzy(value: mean, conf: _confidence(spread / total, any))
    }

    static func merge(_ a: _Fuzzy, _ b: _Fuzzy) -> _Fuzzy {
        let weight = a.conf + b.conf
        let total = Float(Double(weight) + 1e-6)
        let mean = (a.value * a.conf + b.conf * b.value) / total
        let any = weight - a.conf * b.conf
        let spread = ((a.value - mean) * (a.value - mean) * a.conf + b.conf * ((b.value - mean) * (b.value - mean))) / total
        return _Fuzzy(value: mean, conf: _confidence(spread, any))
    }

    private static func _confidence(_ variance: Float, _ any: Float) -> Float {
        Float((1 - Double(ScanFilter.trap(variance.squareRoot(), 0, 0.5))) * Double(any))
    }
}

private struct _Levels {
    static let bins = 128
    static let tile = 128
    private static let kernel: [Float] = {
        let taps = (-9 ... 9).map { Float(exp(Double(Float($0) * Float($0)) / -18)) }
        let sum = taps.reduce(0, +)
        return taps.map { $0 / sum }
    }()

    let columns: Int
    let rows: Int
    private var tiles: [_Stat]
    private(set) var light = true

    init?(_ gray: ScanBitmap) {
        let short = min(gray.width, gray.height)
        guard short > 1 else { return nil }
        let size = short > 128 ? 128 : Int(scalbn(1.0, Int(logf(Float(short)))))
        columns = gray.width / size
        rows = gray.height / size
        guard columns > 0, rows > 0 else { return nil }
        tiles = Array(repeating: _Stat(), count: (columns + 2) * (rows + 2))
        let left = (gray.width - columns * size) / 2, top = (gray.height - rows * size) / 2
        for y in 0 ..< rows {
            for x in 0 ..< columns {
                self[x, y] = Self._stat(gray, x: left + x * size, y: top + y * size, size: size)
            }
        }
        let spread = _spread()
        let (light, width) = _background(spread)
        self.light = light
        _levels(spread: spread, width: width)
        _extend(spread: spread)
        _extrapolate()
    }

    subscript(x: Int, y: Int) -> _Stat {
        get { tiles[(y + 1) * (columns + 2) + x + 1] }
        set { tiles[(y + 1) * (columns + 2) + x + 1] = newValue }
    }

    private func _neighbour(_ x: Int, _ y: Int, _ k: Int) -> _Stat {
        let dx = [0, -1, 0, 1, -1, 1, -1, 0, 1][k], dy = [0, -1, -1, -1, 0, 0, 1, 1, 1][k]
        let nx = x + dx, ny = y + dy
        return (0 ..< columns).contains(nx) && (0 ..< rows).contains(ny) ? self[nx, ny] : _Stat()
    }

    private static func _stat(_ gray: ScanBitmap, x: Int, y: Int, size: Int) -> _Stat {
        var counts = [Int](repeating: 0, count: 256)
        for row in y ..< y + size {
            let start = row * gray.width + x
            for value in gray.pixels[start ..< start + size] {
                counts[Int(value)] += 1
            }
        }
        let scale = Float(bins) / Float(size * size)
        let histogram = (0 ..< bins).map { Float(counts[2 * $0] + counts[2 * $0 + 1]) * scale }
        let smooth = (0 ..< bins).map { index in
            (-9 ... 9).reduce(Float(0)) { sum, offset in
                let source = index + offset
                return source >= 0 && source < bins ? sum + histogram[source] * kernel[offset + 9] : sum
            }
        }
        let (peak, edges) = _mainPeak(smooth)
        let (left, right) = _tails(smooth)
        let n = Float(bins)
        return _Stat(
            black: Float(left) / n,
            white: Float(right) / n,
            left: Float(left) / n,
            right: Float(right) / n,
            peak: Float(peak) / n,
            peakLeft: Float(edges.lowerBound) / n,
            peakRight: Float(edges.upperBound) / n
        )
    }

    private static func _mainPeak(_ h: [Float]) -> (peak: Int, edges: ClosedRange<Int>) {
        var peak = 0, best = h[0]
        for (index, value) in h.enumerated() where best < value {
            peak = index
            best = value
        }
        let level = (best - 1) * 0.5 + 1
        var left = peak
        while left >= 0, h[left] > level {
            left -= 1
        }
        var right = peak
        while right < h.count, h[right] > level {
            right += 1
        }
        return (peak, max(left, 0) ... min(right, h.count - 1))
    }

    private static func _tails(_ h: [Float]) -> (Int, Int) {
        var left = 0, sum = h[0]
        while sum < 1, left + 1 < h.count {
            left += 1
            sum += h[left]
        }
        var right = h.count - 1
        sum = h[right]
        while sum < 1, right > 0 {
            right -= 1
            sum += h[right]
        }
        return (left, right)
    }

    private func _spread() -> Float {
        var sum: Float = 0
        for y in 0 ..< rows {
            for x in 0 ..< columns {
                sum += self[x, y].right - self[x, y].left
            }
        }
        return sum / Float(rows * columns)
    }

    private func _background(_ spread: Float) -> (light: Bool, width: Float) {
        let scale = Double(spread) + 0.1
        var votes: [_Fuzzy] = [], widths: Float = 0, weights: Float = 0
        for y in 0 ..< rows {
            for x in 0 ..< columns {
                let stat = self[x, y]
                let width = stat.peakRight - stat.peakLeft
                let weight = ScanFilter.trap(Float(Double(stat.right - stat.left - width) / scale), 0, 1)
                let below = stat.peak - stat.left, above = stat.right - stat.peak
                votes.append(_Fuzzy(value: below > above ? 1 : 0, conf: weight * (abs(below - above) / (below + above))))
                widths = width * weight + widths
                weights += weight
            }
        }
        let vote = _Fuzzy.merge(votes)
        return (vote.value >= 0.5, Float(Double(widths) / (Double(weights) + 0.01)))
    }

    private mutating func _levels(spread: Float, width: Float) {
        for y in 0 ..< rows {
            for x in 0 ..< columns {
                var stat = self[x, y]
                let narrow = ScanFilter.trap((stat.peakRight - stat.peakLeft) / width, 1.5, 0)
                let wide = ScanFilter.trap((stat.right - stat.left) / spread, 0.5, 1)
                let ratio = light ? Double((stat.peak - stat.left) / (stat.right - stat.peak))
                    : 1 / Double((stat.peak - stat.left) / (stat.right - stat.peak))
                let side = ratio < 0 ? 0 : ratio <= 1 ? Float(ratio) : 1
                let conf = ScanFilter.trap(narrow * wide * side, 0, 1)
                stat.white = light ? stat.peakLeft : stat.right
                stat.black = light ? stat.left : stat.peakRight
                stat.whiteConf = conf
                stat.blackConf = conf
                self[x, y] = stat
            }
        }
    }

    private mutating func _extend(spread: Float) {
        let whiteGap = Float((light ? 0.05 : 0.25) * Double(spread))
        let blackGap = Float((light ? 0.25 : 0.05) * Double(spread))
        let near = Double(spread) / 5
        let whiteRef: KeyPath<_Stat, Float> = light ? \.peakLeft : \.right
        let blackRef: KeyPath<_Stat, Float> = light ? \.left : \.peak
        for _ in 0 ..< 20 {
            var changed = false
            for y in 0 ..< rows {
                for x in 0 ..< columns {
                    let around = (1 ... 8).map { _neighbour(x, y, $0) }
                    var whites = _Fuzzy.merge(around.map { _Fuzzy(value: $0.white, conf: $0.whiteConf) })
                    var blacks = _Fuzzy.merge(around.map { _Fuzzy(value: $0.black, conf: $0.blackConf) })
                    whites.conf /= 3
                    blacks.conf /= 3
                    var stat = self[x, y]
                    var white = _Fuzzy.merge(_Fuzzy(value: stat.white, conf: stat.whiteConf), whites)
                    var black = _Fuzzy.merge(_Fuzzy(value: stat.black, conf: stat.blackConf), blacks)
                    let paper = stat[keyPath: whiteRef], ink = stat[keyPath: blackRef]
                    if white.conf > 0.5, near > Double(abs(whites.value - paper)), paper - blacks.value > whiteGap {
                        white = _Fuzzy(value: paper, conf: 1)
                    }
                    if black.conf > 0.5, near > Double(abs(blacks.value - ink)), whites.value - ink > blackGap {
                        black = _Fuzzy(value: ink, conf: 1)
                    }
                    if Double(abs(stat.black - black.value) + abs(stat.blackConf - black.conf)) > 0.01
                        || Double(abs(stat.white - white.value) + abs(stat.whiteConf - white.conf)) > 0.01
                    {
                        changed = true
                    }
                    stat.black = black.value
                    stat.blackConf = black.conf
                    stat.white = white.value
                    stat.whiteConf = white.conf
                    self[x, y] = stat
                }
            }
            if !changed { break }
        }
    }

    private mutating func _extrapolate() {
        for x in 0 ..< columns {
            self[x, -1] = self[x, 0]
            self[x, rows] = self[x, rows - 1]
        }
        for y in 0 ..< rows {
            self[-1, y] = self[0, y]
            self[columns, y] = self[columns - 1, y]
        }
        self[-1, -1] = self[0, 0]
        self[columns, -1] = self[columns - 1, 0]
        self[columns, rows] = self[columns - 1, rows - 1]
        self[-1, rows] = self[0, rows - 1]
    }

    func stretch(_ bitmap: inout ScanBitmap) {
        let size = Self.tile, w = bitmap.width, h = bitmap.height
        let across = w / size + 1, down = h / size + 1
        let left = (w - (w / size) * size) / 2 - size / 2, top = (h - (h / size) * size) / 2 - size / 2
        var order: [(Int, Int)] = []
        if h > 255 {
            for j in 1 ..< max(down - 1, 1) {
                for i in 1 ..< max(across - 1, 1) {
                    order.append((i, j))
                }
            }
        }
        for i in 0 ..< across {
            order += [(i, 0), (i, down - 1)]
        }
        for j in 1 ..< max(down - 1, 1) {
            order += [(0, j), (across - 1, j)]
        }
        let (inkShift, paperShift): (Float, Float) = light ? (0, 0.25) : (0.25, 0)
        for (i, j) in order {
            _tile(i, j, origin: (left + i * size, top + j * size), shifts: (inkShift, paperShift), in: &bitmap)
        }
    }

    private func _tile(_ i: Int, _ j: Int, origin: (Int, Int), shifts: (Float, Float), in bitmap: inout ScanBitmap) {
        let size = Self.tile, step: Float = 1 / 127
        let xs = max(0, -origin.0) ..< min(size, bitmap.width - origin.0)
        let ys = max(0, -origin.1) ..< min(size, bitmap.height - origin.1)
        guard !xs.isEmpty, !ys.isEmpty else { return }
        let topLeft = self[i - 1, j - 1], topRight = self[i, j - 1], bottomRight = self[i, j], bottomLeft = self[i - 1, j]
        let channels = bitmap.channels, width = bitmap.width
        for y in ys {
            let a = Float(127 - y), b = Float(y)
            let near = _span(
                black: (bottomLeft.black * b + a * topLeft.black) * step,
                white: (bottomLeft.white * b + a * topLeft.white) * step,
                shifts
            )
            let far = _span(
                black: (bottomRight.black * b + a * topRight.black) * step,
                white: (bottomRight.white * b + a * topRight.white) * step,
                shifts
            )
            let lowStep = (far.low - near.low) * step
            let rangeStep = (far.high - near.high) * step - lowStep
            let row = (origin.1 + y) * width
            bitmap.pixels.withUnsafeMutableBufferPointer { pixels in
                for x in xs {
                    let low = near.low * 255 + Float(x) * lowStep * 255
                    let range = (near.high - near.low) + Float(x) * rangeStep
                    let index = (row + origin.0 + x) * channels
                    if channels == 1 {
                        pixels[index] = Self._gray(pixels[index], low: low, range: range)
                    } else {
                        Self._color(pixels, at: index, low: low, range: range)
                    }
                }
            }
        }
    }

    private func _span(black: Float, white: Float, _ shifts: (Float, Float)) -> (low: Float, high: Float) {
        let range = white - black
        let high = white + -shifts.0 * range, low = black + shifts.1 * range
        if low <= high { return (low, high) }
        return ((high + low) * 0.5, (high + low) * 0.5)
    }

    private static func _gray(_ value: UInt8, low: Float, range: Float) -> UInt8 {
        let level = (Float(value) - low) / range
        if level <= 255, level >= 0 { return UInt8(level) }
        return level > 255 ? 255 : 0
    }

    private static func _color(_ pixels: UnsafeMutableBufferPointer<UInt8>, at index: Int, low: Float, range: Float) {
        let c0 = Float(pixels[index]), c1 = Float(pixels[index + 1]), c2 = Float(pixels[index + 2])
        let floor = min(c1 < c0 ? c1 : c0, c2)
        let luma = Double(pixels[index + 2]) * 0.3 + Double(pixels[index + 1]) * 0.59 + Double(pixels[index]) * 0.11
        let level = Float((luma - Double(low)) / Double(range))
        let d0 = c0 - floor, d1 = c1 - floor, d2 = c2 - floor
        let pair = d1 > d0 ? d1 : d0
        let peak = d2 > pair ? d2 : pair
        let saturation = max(Double(d2) * 0.3, max(Double(d1), 2 * Double(d0)))
        var gain = Float(saturation + Double(level) * -0.1)
        gain = 255 / peak < gain ? 255 / peak : gain
        gain = gain < 0 ? 0 : gain <= 2 ? gain : 2
        var base = 255 - peak * gain
        base = base < level ? base : level
        base = base < 0 ? 0 : base
        pixels[index] = _byte(base + d0 * gain)
        pixels[index + 1] = _byte(base + d1 * gain)
        pixels[index + 2] = _byte(base + d2 * gain)
    }

    private static func _byte(_ value: Float) -> UInt8 {
        value.isNaN ? 0 : UInt8(clamping: Int(max(min(value, 255), 0)))
    }
}
