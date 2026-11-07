#if os(macOS)
import AppKit
import SwiftUI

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

extension CGImage {
    func prepared() -> CGImage {
        self
    }
}

extension Image {
    init(platformImage image: NSImage) {
        self.init(nsImage: image)
    }
}
#endif
