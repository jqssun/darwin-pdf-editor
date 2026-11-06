#if os(macOS)
import AppKit
import CoreImage

extension Theme {
    var filters: [CIFilter] {
        guard let rows else { return [] }
        let vector = { (row: [CGFloat]) in CIVector(x: row[0], y: row[1], z: row[2], w: 0) }
        let color = CIFilter(name: "CIColorMatrix", parameters: [
            "inputRVector": vector(rows[0]),
            "inputGVector": vector(rows[1]),
            "inputBVector": vector(rows[2]),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputBiasVector": CIVector(x: rows[0][3], y: rows[1][3], z: rows[2][3], w: 0)
        ])
        return [CIFilter(name: "CILinearToSRGBToneCurve"), color, CIFilter(name: "CISRGBToneCurveToLinear")].compactMap(\.self)
    }
}

extension NSColor {
    static var themeGap: NSColor {
        .windowBackgroundColor
    }
}
#endif
