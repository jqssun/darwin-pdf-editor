#if os(iOS)
import SwiftUI
import UIKit

extension UIImage {
    convenience init?(contentsOf url: URL) {
        self.init(contentsOfFile: url.path)
    }

    static func drawn(_ size: CGSize, template: Bool = false, _ draw: @escaping (CGContext, CGRect) -> Void) -> UIImage {
        let image = UIGraphicsImageRenderer(size: size, format: _format()).image { renderer in
            renderer.cgContext.translateBy(x: 0, y: size.height)
            renderer.cgContext.scaleBy(x: 1, y: -1)
            draw(renderer.cgContext, CGRect(origin: .zero, size: size))
        }
        return template ? image.withRenderingMode(.alwaysTemplate) : image
    }

    var bitmap: CGImage? {
        if imageOrientation == .up, let cgImage { return cgImage }
        let format = Self._format()
        format.scale = scale
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in draw(at: .zero) }.cgImage
    }

    private static func _format() -> UIGraphicsImageRendererFormat {
        let format = UIGraphicsImageRendererFormat.preferred()
        format.preferredRange = .standard
        return format
    }
}

extension CGImage {
    // core animation copies bitmap
    func prepared() -> CGImage {
        UIImage(cgImage: self).preparingForDisplay()?.cgImage ?? self
    }
}

extension Image {
    init(platformImage image: UIImage) {
        self.init(uiImage: image.withRenderingMode(.alwaysOriginal))
    }
}
#endif
