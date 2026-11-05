import CoreImage
import Foundation
#if os(iOS)
import UIKit
#endif

enum ScanDeskew {
    static func straighten(_ bitmap: ScanBitmap) -> ScanBitmap {
        guard let gray = bitmap.gray, let angle = angle(of: gray), angle != 0, let image = bitmap.image,
              let rotated = _rotate(image, by: Double(angle)), let result = ScanBitmap(rotated, gray: bitmap.isGray, paper: true)
        else { return bitmap }
        return result
    }

    static func angle(of gray: ScanBitmap) -> Float? {
        guard gray.width > 0, gray.height > 0 else { return nil }
        var normal = gray
        _normalize(&normal)
        let raw = Int(Float(min(gray.width, gray.height)) / 20), step = raw < 2 ? 1 : raw
        let axes = [
            _strips(normal.pixels, width: normal.width, height: normal.height, step: step),
            _strips(normal.transposed.pixels, width: normal.height, height: normal.width, step: step)
        ]
        var shifts: [[(shift: Float, weight: Float)]] = [[], []]
        for (axis, strips) in axes.enumerated() {
            for row in 0 ..< max(strips.rows - 1, 0) {
                let a = strips.row(row), b = strips.row(row + 1)
                let scores = (-10 ... 10).map { _correlation(a, b, shift: $0) }
                var best = 0
                for index in scores.indices where scores[best] < scores[index] {
                    best = index
                }
                let peak = _refine(scores, at: best, sigma: 1.5) - 10
                shifts[axis].append((axis == 0 ? peak : -peak, scores[best]))
            }
        }
        let means = shifts.map { list in list.reduce(Float(0)) { $0 + $1.weight } / Float(list.count) }
        let chosen = means[0] <= means[1] ? shifts[1] : shifts[0]
        let center = _average(chosen, around: nil)
        return atanf(_average(chosen, around: center) / Float(step))
    }

    private struct _Strips {
        let width: Int
        let rows: Int
        let pixels: [UInt8]

        func row(_ index: Int) -> ArraySlice<UInt8> {
            pixels[index * width ..< (index + 1) * width]
        }
    }

    private static func _normalize(_ gray: inout ScanBitmap) {
        var counts = [Int](repeating: 0, count: 256)
        for value in gray.pixels {
            counts[Int(value)] += 1
        }
        let limit = Int(Float(gray.pixels.count) * 0.04)
        var low = 256, sum = 0
        for (index, count) in counts.enumerated() {
            sum += count
            if sum >= limit {
                low = index
                break
            }
        }
        var high = -1
        sum = 0
        for index in counts.indices.reversed() {
            sum += counts[index]
            if sum >= limit {
                high = index
                break
            }
        }
        let scale = 255 / (Float(high) - Float(low))
        gray.pixels = gray.pixels.map { value in
            var level = scale * (Float(value) - Float(low)) + 0.5
            level = level.isNaN ? 255.5 : min(level, 255.5)
            return level <= 0 ? 0 : UInt8(Int(level))
        }
    }

    private static func _strips(_ pixels: [UInt8], width: Int, height: Int, step: Int) -> _Strips {
        let rows = height / step
        var out = [UInt8](repeating: 0, count: rows * width)
        if step == 2 {
            for row in 0 ..< rows {
                for x in 0 ..< width {
                    out[row * width + x] = UInt8((Int(pixels[2 * row * width + x]) + Int(pixels[(2 * row + 1) * width + x])) >> 1)
                }
            }
        } else {
            let offset = (height - rows * step) / 2
            for row in 0 ..< rows {
                for x in 0 ..< width {
                    var sum = 0
                    for y in offset + row * step ..< offset + (row + 1) * step {
                        sum += Int(pixels[y * width + x])
                    }
                    out[row * width + x] = UInt8(Int((1 / Float(step)) * Float(sum) + 0.5))
                }
            }
        }
        return _Strips(width: width, rows: rows, pixels: out)
    }

    private static func _correlation(_ a: ArraySlice<UInt8>, _ b: ArraySlice<UInt8>, shift: Int) -> Float {
        let skipA = max(shift, 0), skipB = max(-shift, 0)
        let count = min(min(a.count, shift + b.count) - skipA, min(b.count, a.count - shift) - skipB)
        guard count >= 1 else { return 0 }
        var product: Float = 0, sumA: Float = 0, sumB: Float = 0
        for index in 0 ..< count {
            let x = Float(a[a.startIndex + skipA + index]), y = Float(b[b.startIndex + skipB + index])
            product += y * x
            sumA += x
            sumB += y
        }
        return product - sumB * sumA / Float(count)
    }

    private static func _refine(_ scores: [Float], at index: Int, sigma: Float) -> Float {
        let radius = Float(Int(Double(sigma) * 2.5 + 0.5)), last = scores.count - 1
        let spread = (Double(sigma) + Double(sigma)) * Double(sigma)
        func smooth(_ x: Float) -> Float {
            let high = min(last, Int((x + radius).rounded(.toNearestOrAwayFromZero)))
            let low = max(0, Int((x - radius).rounded(.toNearestOrAwayFromZero)))
            guard low <= high else { return .nan }
            var weights: Float = 0, sum: Float = 0
            for j in low ... high {
                let d = Float(j) - x
                let weight = Float(exp(Double(-(d * d)) / spread))
                weights += weight
                sum += weight * scores[j]
            }
            return sum / weights
        }
        var x = Float(index) + -2 + -0.1
        var current = smooth(x), previous = smooth(x + -0.1)
        while true {
            let value = current
            x += 0.1
            current = smooth(x + 0.1)
            guard x <= Float(index) + 2 else { break }
            if current < value, !value.isNaN, !previous.isNaN, !(value < previous) { break }
            previous = value
        }
        return x
    }

    private static func _average(_ pairs: [(shift: Float, weight: Float)], around center: Float?) -> Float {
        var sum: Float = 0, weights: Float = 0
        for pair in pairs where center.map({ abs(pair.shift - $0) <= 0.5 }) ?? true {
            weights += pair.weight
            sum += pair.weight * pair.shift
        }
        return weights == 0 ? 0 : sum / weights
    }

    private static func _rotate(_ image: CGImage, by angle: Double) -> CGImage? {
        let input = CIImage(cgImage: image)
        #if os(macOS)
        let transform = NSAffineTransform()
        transform.rotate(byRadians: angle)
        #else
        let transform = NSValue(cgAffineTransform: CGAffineTransform(rotationAngle: angle))
        #endif
        guard let turn = CIFilter(name: "CIAffineTransform") else { return nil }
        turn.setValue(input, forKey: kCIInputImageKey)
        turn.setValue(transform, forKey: kCIInputTransformKey)
        guard let rotated = turn.outputImage, let crop = CIFilter(name: "CICrop") else { return nil }
        let outer = rotated.extent, inner = input.extent
        crop.setValue(rotated, forKey: kCIInputImageKey)
        crop.setValue(CIVector(
            x: outer.minX + CGFloat(Int(outer.width - inner.width) / 2),
            y: outer.minY + CGFloat(Int(outer.height - inner.height) / 2),
            z: inner.width,
            w: inner.height
        ), forKey: "inputRectangle")
        guard let output = crop.outputImage else { return nil }
        return CIContext().createCGImage(output, from: output.extent)
    }
}
