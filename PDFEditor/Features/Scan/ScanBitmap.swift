import CoreGraphics

struct ScanBitmap {
    let width: Int
    let height: Int
    let channels: Int
    var pixels: [UInt8]

    var isGray: Bool {
        channels == 1
    }

    init(width: Int, height: Int, channels: Int, pixels: [UInt8]) {
        self.width = width
        self.height = height
        self.channels = channels
        self.pixels = pixels
    }

    init?(_ image: CGImage, gray: Bool, paper: Bool = false) {
        let width = image.width, height = image.height
        self.width = width
        self.height = height
        channels = gray ? 1 : 4
        var pixels = [UInt8](repeating: 0, count: width * height * channels)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = Self._context(buffer.baseAddress, width: width, height: height, gray: gray) else { return false }
            if paper {
                context.setFillColor(gray: 1, alpha: 1)
                context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        self.pixels = pixels
    }

    var gray: ScanBitmap? {
        isGray ? self : image.flatMap { ScanBitmap($0, gray: true) }
    }

    var transposed: ScanBitmap {
        var out = pixels
        for y in 0 ..< height {
            for x in 0 ..< width {
                for c in 0 ..< channels {
                    out[(x * height + y) * channels + c] = pixels[(y * width + x) * channels + c]
                }
            }
        }
        return ScanBitmap(width: height, height: width, channels: channels, pixels: out)
    }

    var image: CGImage? {
        var copy = pixels
        return copy.withUnsafeMutableBytes { Self._context($0.baseAddress, width: width, height: height, gray: isGray)?.makeImage() }
    }

    private static func _context(_ data: UnsafeMutableRawPointer?, width: Int, height: Int, gray: Bool) -> CGContext? {
        CGContext(
            data: data,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * (gray ? 1 : 4),
            space: gray ? CGColorSpaceCreateDeviceGray() : CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: (gray ? CGImageAlphaInfo.none : .noneSkipLast).rawValue
        )
    }
}
