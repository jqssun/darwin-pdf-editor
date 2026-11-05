import SwiftUI
#if os(macOS)
import AppKit

extension NSImage {
    static func drawn(_ size: CGSize, template: Bool = false, _ draw: @escaping (CGContext, CGRect) -> Void) -> NSImage {
        let image = NSImage(size: size, flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            draw(context, rect)
            return true
        }
        image.isTemplate = template
        return image
    }

    var bitmap: CGImage? {
        cgImage(forProposedRect: nil, context: nil, hints: nil)
    }
}

extension Image {
    init(platformImage image: NSImage) {
        self.init(nsImage: image)
    }
}
#else
import UIKit

extension UIImage {
    convenience init?(contentsOf url: URL) {
        self.init(contentsOfFile: url.path)
    }

    static func drawn(_ size: CGSize, template: Bool = false, _ draw: @escaping (CGContext, CGRect) -> Void) -> UIImage {
        let image = UIGraphicsImageRenderer(size: size).image { renderer in
            renderer.cgContext.translateBy(x: 0, y: size.height)
            renderer.cgContext.scaleBy(x: 1, y: -1)
            draw(renderer.cgContext, CGRect(origin: .zero, size: size))
        }
        return template ? image.withRenderingMode(.alwaysTemplate) : image
    }

    var bitmap: CGImage? {
        if imageOrientation == .up, let cgImage { return cgImage }
        let format = UIGraphicsImageRendererFormat.preferred()
        format.scale = scale
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in draw(at: .zero) }.cgImage
    }
}

extension Image {
    init(platformImage image: UIImage) {
        self.init(uiImage: image)
    }
}
#endif
