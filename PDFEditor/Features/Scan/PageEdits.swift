import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum ContentDetector {
    static let dpi: CGFloat = 50

    /// page space
    static func contentRect(of page: CGPDFPage) -> CGRect? {
        guard let ink = _Ink(page) else { return nil }
        let rowNoise = max(1, ink.width / 100), columnNoise = max(1, ink.height / 100)
        guard let top = ink.rows.firstIndex(where: { $0 > rowNoise }), let bottom = ink.rows.lastIndex(where: { $0 > rowNoise }),
              let left = ink.columns.firstIndex(where: { $0 > columnNoise }), let right = ink.columns.lastIndex(where: { $0 > columnNoise })
        else { return nil }
        let size = page.displaySize
        let pad = min(size.width, size.height) * 0.02
        let found = CGRect(
            x: CGFloat(left) / ink.scaleX,
            y: CGFloat(ink.height - bottom - 1) / ink.scaleY,
            width: CGFloat(right - left + 1) / ink.scaleX,
            height: CGFloat(bottom - top + 1) / ink.scaleY
        )
        let display = found.insetBy(dx: -pad, dy: -pad).intersection(CGRect(origin: .zero, size: size))
        return display.applying(page.displayTransform.inverted()).standardized
    }

    /// display space
    static func splitCut(of page: CGPDFPage) -> CGFloat? {
        let size = page.displaySize
        guard size.width > size.height, let ink = _Ink(page) else { return nil }
        let band = Int(CGFloat(ink.width) * 0.4) ... Int(CGFloat(ink.width) * 0.6)
        let smooth = band.map { x in (x - 2 ... x + 2).reduce(0) { $0 + (ink.columns.indices.contains($1) ? ink.columns[$1] : 0) } }
        guard let low = smooth.min() else { return size.width / 2 }
        let center = CGFloat(ink.width) / 2
        let best = zip(band, smooth).filter { $0.1 == low }.min { abs(CGFloat($0.0) - center) < abs(CGFloat($1.0) - center) }?
            .0 ?? Int(center)
        return (CGFloat(best) + 0.5) / ink.scaleX
    }

    private struct _Ink {
        let width: Int
        let height: Int
        let rows: [Int]
        let columns: [Int]
        let scaleX: CGFloat
        let scaleY: CGFloat

        init?(_ page: CGPDFPage) {
            guard let image = PageRaster.render(page, dpi: ContentDetector.dpi), let data = image.dataProvider?.data,
                  let bytes = CFDataGetBytePtr(data) else { return nil }
            let size = page.displaySize
            width = image.width
            height = image.height
            scaleX = CGFloat(width) / size.width
            scaleY = CGFloat(height) / size.height
            var histogram = [Int](repeating: 0, count: 256)
            for y in 0 ..< height {
                for x in 0 ..< width {
                    histogram[Int(bytes[y * image.bytesPerRow + x])] += 1
                }
            }
            let paper = ScanFilter.percentile(histogram, 0.9)
            let threshold = UInt8(clamping: paper - max(48, paper / 4))
            var rows = [Int](repeating: 0, count: height), columns = [Int](repeating: 0, count: width)
            for y in 0 ..< height {
                for x in 0 ..< width where bytes[y * image.bytesPerRow + x] < threshold {
                    rows[y] += 1
                    columns[x] += 1
                }
            }
            self.rows = rows
            self.columns = columns
        }
    }
}

enum ColorFilter: String, CaseIterable, Identifiable {
    case none
    case colorScan
    case blackAndWhite

    var id: Self {
        self
    }
}

/// minimal tile statistics implementation
enum ScanFilter {
    static let tile = 128

    static func apply(_ filter: ColorFilter, to image: CGImage) -> CGImage? {
        guard filter != .none else { return image }
        let width = image.width, height = image.height
        let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let source = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: rgb,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ),
            let pixels = source.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        source.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var gray = [UInt8](repeating: 0, count: width * height)
        for index in 0 ..< width * height {
            let pixel = pixels + index * 4
            gray[index] = UInt8((Int(pixel[0]) * 77 + Int(pixel[1]) * 150 + Int(pixel[2]) * 29) >> 8)
        }
        let paper = _paper(gray, width: width, height: height)
        let color = filter == .colorScan
        let channels = color ? 4 : 1
        let space = color ? rgb : CGColorSpaceCreateDeviceGray()
        guard let output = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * channels,
            space: space,
            bitmapInfo: (color ? CGImageAlphaInfo.noneSkipLast : .none).rawValue
        ),
            let out = output.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let low: Float = color ? 0.1 : 0.25, high: Float = 0.9
        for y in 0 ..< height {
            for x in 0 ..< width {
                let index = y * width + x
                let white = max(paper.level(x: x, y: y), 1)
                if color {
                    for channel in 0 ..< 3 {
                        out[index * 4 + channel] = _curve(Float(pixels[index * 4 + channel]) / white, low, high)
                    }
                } else {
                    out[index] = _curve(Float(gray[index]) / white, low, high)
                }
            }
        }
        return output.makeImage()
    }

    static func percentile(_ histogram: [Int], _ fraction: Double) -> Int {
        let target = Int(Double(histogram.reduce(0, +)) * fraction)
        var seen = 0
        for (value, count) in histogram.enumerated() {
            seen += count
            if seen > target { return value }
        }
        return 255
    }

    private static func _curve(_ value: Float, _ low: Float, _ high: Float) -> UInt8 {
        UInt8(max(0, min(1, (value - low) / (high - low))) * 255)
    }

    private static func _paper(_ gray: [UInt8], width: Int, height: Int) -> _Paper {
        let columns = (width + tile - 1) / tile, rows = (height + tile - 1) / tile
        var global = [Int](repeating: 0, count: 256)
        var tiles: [[Int]] = Array(repeating: [Int](repeating: 0, count: 256), count: columns * rows)
        for y in 0 ..< height {
            for x in 0 ..< width {
                let value = Int(gray[y * width + x])
                tiles[(y / tile) * columns + x / tile][value] += 1
                global[value] += 1
            }
        }
        let floor = Float(percentile(global, 0.9)) * 0.5
        return _Paper(columns: columns, rows: rows, levels: tiles.map { max(Float(percentile($0, 0.9)), floor) })
    }

    private struct _Paper {
        let columns: Int
        let rows: Int
        let levels: [Float]

        func level(x: Int, y: Int) -> Float {
            let fx = min(max((Float(x) + 0.5) / Float(ScanFilter.tile) - 0.5, 0), Float(columns - 1))
            let fy = min(max((Float(y) + 0.5) / Float(ScanFilter.tile) - 0.5, 0), Float(rows - 1))
            let x0 = Int(fx), y0 = Int(fy), x1 = min(x0 + 1, columns - 1), y1 = min(y0 + 1, rows - 1)
            let tx = fx - Float(x0), ty = fy - Float(y0)
            let top = levels[y0 * columns + x0] * (1 - tx) + levels[y0 * columns + x1] * tx
            let bottom = levels[y1 * columns + x0] * (1 - tx) + levels[y1 * columns + x1] * tx
            return top * (1 - ty) + bottom * ty
        }
    }
}

enum PageEdits {
    /// cut is display space
    static func split(_ page: CGPDFPage, at cut: CGFloat) -> [Data] {
        let size = page.displaySize
        let back = page.displayTransform.inverted()
        return [CGRect(x: 0, y: 0, width: cut, height: size.height), CGRect(x: cut, y: 0, width: size.width - cut, height: size.height)]
            .compactMap { PageWriter.page(from: page, media: $0.applying(back).standardized) }
    }

    static func clearMargins(_ page: CGPDFPage, keeping content: CGRect, color: CGColor) -> Data? {
        let crop = page.getBoxRect(.cropBox)
        return PageWriter.page(from: page) { context in
            context.setFillColor(color)
            context.addRect(crop)
            context.addRect(content.intersection(crop))
            context.fillPath(using: .evenOdd)
        }
    }

    /// filters scan at its own resolution
    static func enhance(_ page: CGPDFPage, filter: ColorFilter) -> Data? {
        guard filter != .none, let scan = PageImages.dominant(on: page),
              let raster = PageRaster.render(page, dpi: min(max(scan.dpi, 72), 600), gray: false),
              let filtered = ScanFilter.apply(filter, to: raster) else { return nil }
        let image = filter == .colorScan ? _jpeg(filtered) ?? filtered : filtered
        let size = page.displaySize
        return PageWriter.page(from: page, original: false) { context in
            context.concatenate(page.displayTransform.inverted())
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(origin: .zero, size: size))
        }
    }

    private static func _jpeg(_ image: CGImage) -> CGImage? {
        guard let data = image.data(as: .jpeg, quality: 0.85),
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}
