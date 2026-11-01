import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

extension CGImage {
    func data(as type: UTType, quality: CGFloat? = nil) -> Data? {
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, self, quality.map { [kCGImageDestinationLossyCompressionQuality: $0] as CFDictionary })
        return CGImageDestinationFinalize(destination) ? out as Data : nil
    }
}
