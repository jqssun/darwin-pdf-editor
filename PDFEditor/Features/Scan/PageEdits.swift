import CoreGraphics
import Foundation

enum ContentDetector {
    static let dpi: CGFloat = 50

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
            let paper = Self._percentile(histogram, 0.9)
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

        private static func _percentile(_ histogram: [Int], _ fraction: Double) -> Int {
            let target = Int(Double(histogram.reduce(0, +)) * fraction)
            var seen = 0
            for (value, count) in histogram.enumerated() {
                seen += count
                if seen > target { return value }
            }
            return 255
        }
    }
}

enum PageEdits {
    static func clearMargins(_ page: Page, keeping content: CGRect, color: CGColor) throws {
        let crop = page.cropBox
        try page.overlay { $0.fill(crop, outside: content.intersection(crop), color: color) }
    }
}

extension PageBuilder {
    mutating func overlay(_ rect: CGRect, draw: (CGContext) -> Void) throws {
        try overlay(rect, canvas: Appearance.canvas(rect, draw: draw))
    }

    mutating func overlay(_ rect: CGRect, canvas: Data?) throws {
        guard let canvas, let form = Appearance.form(rect, canvas: canvas, in: store) else { throw PDFFileReader.Unsupported() }
        appended = Data("q /\(xobject(form, prefix: "Fm")) Do Q\n".utf8)
    }
}

extension Page {
    func overlay(_ draw: (CGContext) -> Void) throws {
        var builder = try PageBuilder(PageContent(page: self))
        try builder.overlay(cropBox, draw: draw)
        try builder.build()
    }
}
