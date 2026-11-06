#if os(iOS)
import Accelerate
import UIKit

extension Theme {
    private static let unit: Int16 = 1 << 12

    private var _weights: [Int16]? {
        guard let rows else { return nil }
        let scale = CGFloat(Self.unit)
        var weights = [Int16](repeating: 0, count: 16)
        for (column, row) in [rows[2], rows[1], rows[0]].enumerated() {
            for (input, weight) in [row[2], row[1], row[0], row[3]].enumerated() {
                weights[input * 4 + column] = Int16((weight * scale).rounded())
            }
        }
        weights[15] = Self.unit
        return weights
    }

    func apply(to context: CGContext) {
        guard let weights = _weights, let data = context.data else { return }
        var buffer = vImage_Buffer(
            data: data,
            height: vImagePixelCount(context.height),
            width: vImagePixelCount(context.width),
            rowBytes: context.bytesPerRow
        )
        vImageMatrixMultiply_ARGB8888(&buffer, &buffer, weights, Int32(Self.unit), nil, nil, vImage_Flags(kvImageNoFlags))
    }

    func apply(_ image: CGImage) -> CGImage? {
        guard rows != nil else { return image }
        guard let context = CGContext.render(width: image.width, height: image.height, space: image.colorSpace, alpha: true)
        else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        apply(to: context)
        return context.makeImage()
    }
}

extension UIColor {
    static var themeGap: UIColor {
        .secondarySystemBackground
    }
}
#endif
