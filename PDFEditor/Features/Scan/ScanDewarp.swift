import Accelerate
import Foundation

enum ScanDewarp {
    static let nodes = 100

    struct Mesh {
        let y: [Float]
        let x: [Float]
    }

    static func flatten(_ bitmap: ScanBitmap) -> ScanBitmap {
        guard let gray = bitmap.gray, let mesh = mesh(gray) else { return bitmap }
        return apply(mesh, to: bitmap)
    }

    static func mesh(_ gray: ScanBitmap) -> Mesh? {
        guard gray.width >= 128, gray.height >= 128 else { return nil }
        let raw0 = _cook(gray.pixels, rows: gray.height, columns: gray.width)
        var raw1 = _cook(gray.transposed.pixels, rows: gray.width, columns: gray.height)
        guard min(raw0.count, raw1.count) >= 100 else { return nil }
        let pv0 = _filter(raw0)
        var pv1 = _filter(raw1)
        guard min(pv0.count, pv1.count) >= 10 else { return nil }
        let fold0 = _fold(pv0), fold1 = _fold(pv1)
        pv1 = pv1.map(\.swapped)
        raw1 = raw1.map(\.swapped)
        let folds = _Parted(rows: fold0, columns: fold1, coefficients: [])
        let horizontal = _Parted(rows: fold0, columns: fold1, coefficients: _coefficients(folds.parts(pv1)))
        let vertical = _Parted(rows: fold0, columns: fold1, coefficients: _coefficients(folds.parts(pv0)))
        return _intersect(lines: _integrate(horizontal, transposed: false), curves: _integrate(vertical, transposed: true))
    }

    static func apply(_ mesh: Mesh, to bitmap: ScanBitmap) -> ScanBitmap {
        let w = bitmap.width, h = bitmap.height, n = nodes, channels = bitmap.channels
        let ys = mesh.y.map { ($0 + 0.5) * (Float(h) - 1) }, xs = mesh.x.map { ($0 + 0.5) * (Float(w) - 1) }
        let gy = Float(n - 1) / Float(h - 1), gx = Float(n - 1) / Float(w - 1)
        let py = 1 / gy, px = 1 / gx
        var out = [UInt8](repeating: channels == 4 ? 255 : 0, count: bitmap.pixels.count)
        let source = bitmap.pixels
        func corner(_ grid: [Float], _ y: Int, _ x: Int) -> Float {
            _linterp(grid, n, gy * Float(y), gx * Float(x))
        }
        for i in 0 ... n - 2 {
            let y0 = min(max(Int(py * Float(i) + 0.5), 0), h - 1), y1 = min(max(Int(py * Float(i + 1) + 0.5), 0), h - 1)
            let dy = y1 - y0, inverse = 1 / Float(dy)
            for j in 0 ... n - 2 {
                let x0 = min(max(Int(px * Float(j) + 0.5), 0), w - 1), x1 = min(max(Int(px * Float(j + 1) + 0.5), 0), w - 1)
                let y00 = corner(ys, y0, x0), y01 = corner(ys, y0, x1), y10 = corner(ys, y1, x0), y11 = corner(ys, y1, x1)
                let x00 = corner(xs, y0, x0), x01 = corner(xs, y0, x1), x10 = corner(xs, y1, x0), x11 = corner(xs, y1, x1)
                let count = x1 - x0 + 1
                let us = count == 1 ? [Float(1)] : _linspace(count, 0, 1)
                for r in 0 ... dy {
                    let t = inverse * Float(r)
                    let yl = y10 * t + y00 * (1 - t), yr = y11 * t + y01 * (1 - t)
                    let xl = x10 * t + x00 * (1 - t), xr = x11 * t + x01 * (1 - t)
                    for k in 0 ..< count {
                        let u = us[k], v = 1 - u
                        let sy = u * yr + v * yl, sx = u * xr + v * xl
                        let iy = min(max(Int(sy), 0), h - 1), ix = min(max(Int(sx), 0), w - 1)
                        let iy1 = min(iy + 1, h - 1), ix1 = min(ix + 1, w - 1)
                        let fy = sy - Float(iy), fx = sx - Float(ix)
                        let target = ((y0 + r) * w + x0 + k) * channels
                        for c in 0 ..< min(channels, 3) {
                            let p = (1 - fy) * Float(source[(iy * w + ix) * channels + c]) + fy *
                                Float(source[(iy1 * w + ix) * channels + c])
                            let q = (1 - fy) * Float(source[(iy * w + ix1) * channels + c]) + fy *
                                Float(source[(iy1 * w + ix1) * channels + c])
                            out[target + c] = _byte((1 - fx) * p + fx * q)
                        }
                    }
                }
            }
        }
        return ScanBitmap(width: w, height: h, channels: channels, pixels: out)
    }

    private static func _byte(_ value: Float) -> UInt8 {
        guard value.isFinite, abs(value) < 2_147_483_648 else { return 0 }
        return UInt8(truncatingIfNeeded: Int32(value))
    }

    private static func _linterp(_ grid: [Float], _ n: Int, _ p0: Float, _ p1: Float) -> Float {
        let i0 = min(max(Int(p0), 0), n - 1), i1 = min(i0 + 1, n - 1)
        let j0 = min(max(Int(p1), 0), n - 1), j1 = min(j0 + 1, n - 1)
        let fx = p0 - Float(i0), fy = p1 - Float(j0)
        let v0 = grid[i1 + n * j0] * fx + (1 - fx) * grid[i0 + n * j0]
        let v1 = grid[i1 + n * j1] * fx + (1 - fx) * grid[i0 + n * j1]
        return v1 * fy + (1 - fy) * v0
    }

    private static func _linspace(_ count: Int, _ low: Float, _ high: Float) -> [Float] {
        let step = (high - low) / Float(count - 1)
        return (0 ..< count).map { $0 == count - 1 ? high : low + Float($0) * step }
    }
}

private struct _Sample {
    var u: Float
    var v: Float
    var z: Float
    var w: Float

    var swapped: _Sample {
        _Sample(u: v, v: u, z: z, w: w)
    }
}

private extension ScanDewarp {
    private static func _cook(_ pixels: [UInt8], rows: Int, columns: Int) -> [_Sample] {
        [(108, 54), (72, 36), (48, 24), (32, 16)].flatMap { grid -> [_Sample] in
            let scale = Float(108 / Double(grid.0) * (108 / Double(grid.0)))
            return _skew(_Grid(pixels, rows: rows, columns: columns, across: grid.0, down: grid.1)).map {
                _Sample(u: $0.u, v: $0.v, z: $0.z, w: $0.w * scale)
            }
        }
    }

    private struct _Grid {
        let rows: Int
        let columns: Int
        let count: (Int, Int)
        let step: (Int, Int)
        let offset: (Int, Int)
        let window: [Float]
        let bands: [Float]

        init(_ pixels: [UInt8], rows: Int, columns: Int, across: Int, down: Int) {
            self.rows = rows
            self.columns = columns
            count = (across, down)
            step = ((rows - 2) / (across + 1), (columns - 2) / (down + 1))
            offset = ((rows - step.0 * (across + 1)) / 2 + 1, (columns - step.1 * (down + 1)) / 2 + 1)
            let rowWindow = Self._window(2 * step.0)
            window = Self._window(2 * step.1)
            var bands = [Float](repeating: 0, count: across * columns)
            let scale = 0.0019607844 / Float(step.0)
            for i in 0 ..< across {
                let top = offset.0 + step.0 * i
                for c in 0 ..< columns {
                    var sum: Float = 0
                    for u in 0 ..< 2 * step.0 {
                        sum = sum.addingProduct(Float(pixels[(top + u) * columns + c]), rowWindow[u])
                    }
                    bands[i * columns + c] = sum * scale
                }
            }
            self.bands = bands
        }

        private static func _window(_ length: Int) -> [Float] {
            var w = (0 ..< length).map { u in
                u < length - 1 ? cosf((-3.1415927 as Float).addingProduct(Float(u), 6.2831855 / Float(length - 1))) : -1
            }
            let shift = 1 - w.reduce(0, +) / Float(length)
            w = w.map { $0 + shift }
            return w
        }

        func block(_ i: Int, _ j: Int) -> [Float] {
            let start = i * columns + offset.1 + j * step.1
            let s = (0 ..< window.count).map { bands[start + $0] * window[$0] }
            let mean = s.reduce(0, +) / Float(window.count)
            return (0 ..< s.count).map { s[$0] - window[$0] * mean }
        }
    }

    private static func _skew(_ grid: _Grid) -> [_Sample] {
        let lag = (2 * grid.step.1) / 3 + 2
        let slope = (-Float(grid.rows) / Float(grid.columns)) / Float(grid.step.0)
        func normal(_ x: [Float]) -> [Float] {
            let rms = (x.reduce(0) { $0 + $1 * $1 } / Float(x.count)).squareRoot() + 0.05
            return x.map { $0 / rms }
        }
        var out: [_Sample] = []
        for j in 0 ..< grid.count.1 {
            var previous = normal(grid.block(0, j))
            let length = Float(previous.count)
            for i in 1 ..< grid.count.0 {
                let current = normal(grid.block(i, j))
                let scores = _correlate(previous, current, lag).map { $0 / length }
                for peak in _peaks(scores, 0.1, 0.1, 10) {
                    out.append(_Sample(
                        u: Float(grid.offset.0 + grid.step.0 * i) / Float(grid.rows) - 0.5,
                        v: Float(grid.offset.1 + grid.step.1 * (j + 1)) / Float(grid.columns) - 0.5,
                        z: slope * (peak.position - Float(lag)),
                        w: peak.value
                    ))
                }
                previous = current
            }
        }
        return out
    }

    private static func _correlate(_ a: [Float], _ b: [Float], _ lag: Int) -> [Float] {
        var padded = [Float](repeating: 0, count: b.count + 2 * lag + 1)
        padded.replaceSubrange(lag ..< lag + b.count, with: b)
        var out = [Float](repeating: 0, count: 2 * lag + 1)
        vDSP_conv(padded, 1, a, 1, &out, 1, vDSP_Length(2 * lag + 1), vDSP_Length(a.count))
        return out
    }

    private static func _peaks(_ c: [Float], _ band: Float, _ floor: Float, _ distance: Float) -> [(position: Float, value: Float)] {
        let n = c.count
        guard n >= 3 else { return [] }
        var candidates: [(position: Float, value: Float)] = []
        for k in 0 ... n - 3 {
            let m = c[k + 1]
            if m > floor, m >= c[k], m >= c[k + 2], m > min(c[k], c[k + 2]) {
                candidates.append((Float(k + 1), m))
            }
        }
        var out: [(position: Float, value: Float)] = []
        for candidate in _separate(candidates, distance) {
            let index = Int(candidate.position), v = candidate.value
            func inside(_ x: Int) -> Bool {
                (1 - band) * v <= c[x] && c[x] <= (1 + band) * v
            }
            var left = index, x = index - 1
            while x >= 1, inside(x) {
                left = x
                x -= 1
            }
            var right = index
            x = index + 1
            while x <= n - 2, inside(x) {
                right = x
                x += 1
            }
            let start = max(left, 3) - 3, end = min(right + 3, n - 1)
            if max(c[start], c[end]) > (1 as Float).addingProduct(-band, 1 + band) * v { continue }
            let weights = c[start ... end].map { max($0, 0.01) }
            let position = weights.enumerated().reduce(Float(0)) { $0 + Float($1.offset) * $1.element } / weights
                .reduce(0, +) + Float(start)
            let i0 = Int((Double(position) - 0.5).rounded(.toNearestOrEven)), i1 = Int((Double(position) + 0.5).rounded(.toNearestOrEven))
            let value = (c[min(max(i0, 0), n - 1)] + c[min(max(i1, 0), n - 1)]) * 0.5
            if value > floor { out.append((position, value)) }
        }
        return _separate(out, distance)
    }

    private static func _separate(_ peaks: [(position: Float, value: Float)], _ distance: Float) -> [(position: Float, value: Float)] {
        guard peaks.count > 1 else { return peaks }
        var out = [peaks[0]]
        for peak in peaks.dropFirst() {
            if !(abs(peak.position - out[out.count - 1].position) < distance) {
                out.append(peak)
            } else if peak.value > out[out.count - 1].value {
                out[out.count - 1] = peak
            }
        }
        return out
    }

    private static func _filter(_ samples: [_Sample]) -> [_Sample] {
        var samples = samples
        for limit in [1.0, 0.775, 0.55, 0.325, 0.1] as [Float] {
            let fit = _Poly.fit(samples, degree: 3, lambda: 3, ridge: true)
            samples = samples.map { sample in
                var sample = sample
                sample.w *= 1 / (1 + abs(sample.z - fit.value(sample.u, sample.v)) / limit)
                sample.w *= 1.05
                return sample
            }
            samples = samples.filter { $0.w > 0.1 }
        }
        return samples
    }

    private static func _fold(_ samples: [_Sample]) -> Float? {
        let whole = _Poly.fit(samples, degree: 3, lambda: 0.2, ridge: false).error(samples)
        let scores = (0 ..< 50).map { k -> Float in
            let t = k == 49 ? 0.2 : -0.2 + Float(k) * (0.4 / 49)
            let a = samples.map { s in _Sample(u: s.u, v: s.v, z: s.z, w: s.u + t > 0 ? s.w : 0) }
            let b = samples.map { s in _Sample(u: s.u, v: s.v, z: s.z, w: s.u + t > 0 ? 0 : s.w) }
            guard min(a.reduce(0) { $0 + $1.w }, b.reduce(0) { $0 + $1.w }) >= 20 else { return 0 }
            return (whole - _Poly.bilinear(a).error(a) - _Poly.bilinear(b).error(b)) / (whole + 1e-4)
        }
        let peaks = _peaks(scores, 0.03, 0.09, 10)
        guard let first = peaks.firstIndex(where: { $0.position > 3 }), let last = peaks.lastIndex(where: { $0.position < 47 }),
              first <= last else { return nil }
        var best = peaks[first]
        for peak in peaks[first ... last] where peak.value > best.value {
            best = peak
        }
        return ((best.position / 49) - 0.5) * 2 * 0.2
    }

    private static func _coefficients(_ parts: [[_Sample]]) -> [_Poly] {
        parts.map { part in
            let kept = _Poly.trimmed(part)
            let weight = kept.reduce(Float(0)) { $0 + $1.w }
            let c = max(min((weight / (Float(kept.count) + 500) + -0.25) / 0.15, 1), 0)
            return _Poly.fit(kept, degree: 4, lambda: powf(10, (3 as Float).addingProduct(c, -8)), ridge: true).negated
        }
    }

    private struct _Parted {
        let rows: Float?
        let columns: Float?
        let coefficients: [_Poly]

        func split(_ points: [(u: Float, v: Float)]) -> [[Int]] {
            var parts = [Array(points.indices)]
            if let rows {
                parts = parts.flatMap { part in [part.filter { rows + points[$0].u > 0 }, part.filter { rows + points[$0].u <= 0 }] }
            }
            if let columns {
                parts = parts.flatMap { part in [part.filter { columns + points[$0].v > 0 }, part.filter { columns + points[$0].v <= 0 }] }
            }
            return parts
        }

        func parts(_ samples: [_Sample]) -> [[_Sample]] {
            split(samples.map { ($0.u, $0.v) }).map { $0.map { samples[$0] } }
        }

        func values(_ points: [(u: Float, v: Float)]) -> [Float] {
            var out = [Float](repeating: 0, count: points.count)
            for (part, indices) in split(points).enumerated() where part < coefficients.count {
                for index in indices {
                    out[index] = coefficients[part].value(points[index].u, points[index].v)
                }
            }
            return out
        }
    }

    private static func _integrate(_ field: _Parted, transposed: Bool) -> [Float] {
        let n = nodes, mid = n / 2
        let step = ((1 / Float(n - 1)) - 0.5) + 0.5
        let lin = (0 ..< n).map { $0 == n - 1 ? 0.5 : (-0.5 as Float).addingProduct(Float($0), 1 / Float(n - 1)) }
        var m = [Float](repeating: 0, count: n * n)
        m.replaceSubrange(mid * n ..< (mid + 1) * n, with: lin)
        func slopes(_ column: Int, at position: Float) -> [Float] {
            field.values((0 ..< n).map { r in transposed ? (position, m[column * n + r]) : (m[column * n + r], position) })
        }
        for c in mid + 1 ..< n {
            let r = slopes(c - 1, at: lin[c])
            for row in 0 ..< n {
                m[c * n + row] = min(max(m[(c - 1) * n + row] + r[row] * step, -0.5), 0.5)
            }
        }
        for c in stride(from: mid, to: 0, by: -1) {
            let r = slopes(c, at: lin[c - 1])
            for row in 0 ..< n {
                m[(c - 1) * n + row] = min(max(m[c * n + row] - r[row] * step, -0.5), 0.5)
            }
        }
        guard transposed else { return m }
        var t = m
        for r in 0 ..< n {
            for c in 0 ..< n {
                t[c * n + r] = m[r * n + c]
            }
        }
        return t
    }

    private static func _intersect(lines: [Float], curves: [Float]) -> Mesh {
        let n = nodes
        let lin = (0 ..< n).map { $0 == n - 1 ? 0.5 : (-0.5 as Float).addingProduct(Float($0), 1 / Float(n - 1)) }
        var x = [Float](repeating: 0, count: n * n), y = x
        for c in 0 ..< n {
            for r in 0 ..< n {
                x[c * n + r] = lin[c]
                y[c * n + r] = lin[r]
            }
        }
        func position(_ value: Float) -> (Int, Float) {
            let t = (value + 0.5) * Float(n - 1), k = max(0, min(n - 2, Int(t)))
            return (k, t - Float(k))
        }
        var round = 0
        while true {
            var nextX = x, nextY = y, ex: Float = 0, ey: Float = 0
            for c in 0 ..< n {
                for r in 0 ..< n {
                    let index = c * n + r
                    let (kc, fc) = position(x[index])
                    nextY[index] = (1 - fc) * lines[kc * n + r] + fc * lines[(kc + 1) * n + r]
                    let (kr, fr) = position(y[index])
                    nextX[index] = (1 - fr) * curves[c * n + kr] + fr * curves[c * n + kr + 1]
                    ex += (nextX[index] - x[index]) * (nextX[index] - x[index])
                    ey += (nextY[index] - y[index]) * (nextY[index] - y[index])
                }
            }
            x = nextX
            y = nextY
            if round >= 10 { break }
            round += 2
            if Double((ex / Float(n * n) + ey / Float(n * n)).squareRoot()) <= 1e-5 { break }
        }
        return Mesh(y: y, x: x)
    }
}

private struct _Poly {
    let degree: Int
    let c: [Float]

    var negated: _Poly {
        _Poly(degree: degree, c: c.map { -$0 })
    }

    func value(_ u: Float, _ v: Float) -> Float {
        var sum: Float = 0
        for i in 0 ..< degree {
            for j in 0 ..< degree {
                sum += (c[i + degree * j] * powf(u, Float(i))) * powf(v, Float(j))
            }
        }
        return sum
    }

    func error(_ samples: [_Sample]) -> Float {
        samples.reduce(0) { sum, s in
            let d = value(s.u, s.v) - s.z
            return sum + d * d * s.w
        }
    }

    static func fit(_ samples: [_Sample], degree: Int, lambda: Float, ridge: Bool) -> _Poly {
        let size = degree * degree
        guard samples.count > 2 * size - 1 else { return _Poly(degree: degree, c: Array(repeating: 0, count: size)) }
        var gram = [Double](repeating: 0, count: size * size), rhs = [Double](repeating: 0, count: size)
        var basis = [Double](repeating: 0, count: size)
        for s in samples {
            let root = Double(s.w.squareRoot())
            for j in 0 ..< degree {
                for i in 0 ..< degree {
                    basis[i + degree * j] = root * Double(powf(s.u, Float(i))) * Double(powf(s.v, Float(j)))
                }
            }
            for a in 0 ..< size {
                rhs[a] += basis[a] * Double(s.z) * root
                for b in 0 ..< size {
                    gram[a * size + b] += basis[a] * basis[b]
                }
            }
        }
        let (values, vectors) = _Algebra.eigen(gram, size)
        var c = [Double](repeating: 0, count: size)
        for k in 0 ..< size where ridge || values[k] > Double(lambda) {
            let projection = (0 ..< size).reduce(0.0) { $0 + vectors[$1 * size + k] * rhs[$1] }
            let scale = projection / (ridge ? values[k] + Double(lambda) : values[k])
            for a in 0 ..< size {
                c[a] += vectors[a * size + k] * scale
            }
        }
        return _Poly(degree: degree, c: c.map { Float($0) })
    }

    static func bilinear(_ samples: [_Sample]) -> _Poly {
        let n = Float(samples.count), mean = samples.reduce(0) { $0 + $1.w } / n
        func e(_ f: (_Sample) -> Float) -> Double {
            Double(samples.reduce(0) { $0 + f($1) * ($1.w / mean) } / n)
        }
        let x = e { $0.u }, y = e { $0.v }, xy = e { $0.u * $0.v }, xx = e { $0.u * $0.u }, yy = e { $0.v * $0.v }
        let xxy = e { $0.u * $0.u * $0.v }, xyy = e { $0.u * $0.v * $0.v }, xxyy = e { $0.u * $0.u * $0.v * $0.v }
        let m = [1, x, y, xy, x, xx, xy, xxy, y, xy, yy, xyy, xy, xxy, xyy, xxyy]
        let rhs = [e { $0.z }, e { $0.u * $0.z }, e { $0.v * $0.z }, e { $0.u * $0.v * $0.z }]
        return _Poly(degree: 2, c: (_Algebra.solve(m, rhs) ?? [0, 0, 0, 0]).map { Float($0) })
    }

    static func trimmed(_ samples: [_Sample]) -> [_Sample] {
        guard samples.count * 4 > 7 else { return samples }
        let fit = fit(samples, degree: 2, lambda: 0.01, ridge: true)
        return samples.filter { abs(fit.value($0.u, $0.v) - $0.z) < 0.05 }
    }
}

private enum _Algebra {
    static func eigen(_ matrix: [Double], _ n: Int) -> ([Double], [Double]) {
        var a = matrix
        var v = [Double](repeating: 0, count: n * n)
        for i in 0 ..< n {
            v[i * n + i] = 1
        }
        for _ in 0 ..< 100 {
            var off = 0.0
            for p in 0 ..< n {
                for q in p + 1 ..< n {
                    off += a[p * n + q] * a[p * n + q]
                }
            }
            if off < 1e-30 { break }
            for p in 0 ..< n {
                for q in p + 1 ..< n where abs(a[p * n + q]) > 1e-300 {
                    let theta = (a[q * n + q] - a[p * n + p]) / (2 * a[p * n + q])
                    let t = (theta >= 0 ? 1 : -1) / (abs(theta) + (theta * theta + 1).squareRoot())
                    let cos = 1 / (t * t + 1).squareRoot(), sin = t * cos
                    for k in 0 ..< n {
                        let kp = a[k * n + p], kq = a[k * n + q]
                        a[k * n + p] = cos * kp - sin * kq
                        a[k * n + q] = sin * kp + cos * kq
                    }
                    for k in 0 ..< n {
                        let pk = a[p * n + k], qk = a[q * n + k]
                        a[p * n + k] = cos * pk - sin * qk
                        a[q * n + k] = sin * pk + cos * qk
                    }
                    for k in 0 ..< n {
                        let kp = v[k * n + p], kq = v[k * n + q]
                        v[k * n + p] = cos * kp - sin * kq
                        v[k * n + q] = sin * kp + cos * kq
                    }
                }
            }
        }
        return ((0 ..< n).map { a[$0 * n + $0] }, v)
    }

    static func solve(_ matrix: [Double], _ rhs: [Double]) -> [Double]? {
        let n = rhs.count
        var a = matrix, b = rhs
        for col in 0 ..< n {
            guard let pivot = (col ..< n).max(by: { abs(a[$0 * n + col]) < abs(a[$1 * n + col]) }), abs(a[pivot * n + col]) > 1e-300
            else { return nil }
            if pivot != col {
                for k in 0 ..< n {
                    a.swapAt(col * n + k, pivot * n + k)
                }
                b.swapAt(col, pivot)
            }
            for row in col + 1 ..< n {
                let f = a[row * n + col] / a[col * n + col]
                for k in col ..< n {
                    a[row * n + k] -= f * a[col * n + k]
                }
                b[row] -= f * b[col]
            }
        }
        var x = [Double](repeating: 0, count: n)
        for row in stride(from: n - 1, through: 0, by: -1) {
            let rest = (row + 1 ..< n).reduce(0.0) { $0 + a[row * n + $1] * x[$1] }
            x[row] = (b[row] - rest) / a[row * n + row]
        }
        return x
    }
}
