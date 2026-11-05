import CoreGraphics

struct PixelRect: Hashable {
    var x: Int
    var y: Int
    var width: Int
    var height: Int

    func turned(_ turns: Int, in bounds: (width: Int, height: Int)) -> PixelRect {
        var rect = self, bounds = bounds
        for _ in 0 ..< turns {
            rect = PixelRect(x: bounds.height - rect.y - rect.height, y: rect.x, width: rect.height, height: rect.width)
            bounds = (bounds.height, bounds.width)
        }
        return rect
    }

    func covers(_ rect: CGRect, at scale: CGFloat) -> Bool {
        self.rect(at: scale).insetBy(dx: -1 / scale, dy: -1 / scale).contains(rect)
    }

    func rect(at scale: CGFloat) -> CGRect {
        CGRect(x: CGFloat(x) / scale, y: CGFloat(y) / scale, width: CGFloat(width) / scale, height: CGFloat(height) / scale)
    }
}

struct RenderMove {
    let page: Int
    var turns = 0
    var size = CGSize.zero

    func apply(_ image: CGImage, _ key: RenderKey) -> (image: CGImage, key: RenderKey)? {
        guard turns > 0 else { return (image, key.moved(to: page)) }
        guard let turned = image.turned(-90 * turns, canvas: { CGContext.render(width: $0, height: $1, space: image.colorSpace) }) else {
            return nil
        }
        switch key {
        case .thumbnail:
            return (turned, .thumbnail(page: page))
        case let .detail(_, zoomMillis, scaleTag, pixels):
            let factor = CGFloat(zoomMillis) / 1000 * CGFloat(scaleTag) / 100
            let bounds = (Int((size.width * factor).rounded(.up)), Int((size.height * factor).rounded(.up)))
            return (turned, .detail(page: page, zoomMillis: zoomMillis, scaleTag: scaleTag, pixels: pixels.turned(turns, in: bounds)))
        }
    }
}

enum RenderKey: Hashable {
    case thumbnail(page: Int)
    case detail(page: Int, zoomMillis: Int, scaleTag: Int, pixels: PixelRect)

    var page: Int {
        switch self {
        case let .thumbnail(page), let .detail(page, _, _, _):
            page
        }
    }

    func moved(to page: Int) -> RenderKey {
        switch self {
        case .thumbnail: .thumbnail(page: page)
        case let .detail(_, zoomMillis, scaleTag, pixels): .detail(page: page, zoomMillis: zoomMillis, scaleTag: scaleTag, pixels: pixels)
        }
    }
}

struct RenderRequest {
    var key: RenderKey
    var rect: CGRect
    var pageSize: CGSize
    var pixelsPerPoint: CGFloat
    #if os(macOS)
    var space = CGDisplayCopyColorSpace(CGMainDisplayID())
    #else
    var space = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
    #endif
}

protocol PageRendering: AnyObject, Sendable {
    var lanes: Int { get }
    func render(_ request: RenderRequest, isCancelled: @Sendable () -> Bool) -> CGImage?
}

extension PageRendering {
    var lanes: Int {
        1
    }
}

extension RenderRequest {
    static let thumbnailBox = CGSize(width: 362, height: 512)

    static func thumbnail(page: Int, size: CGSize, box: CGSize, scale: CGFloat) -> RenderRequest {
        let fit = min(box.width / max(size.width, 1), box.height / max(size.height, 1))
        return RenderRequest(
            key: .thumbnail(page: page),
            rect: CGRect(origin: .zero, size: size),
            pageSize: size,
            pixelsPerPoint: fit * scale
        )
    }

    static func detail(page: PageFrame, visible: CGRect, bitmap: CGSize, zoom: CGFloat, scale: CGFloat) -> RenderRequest? {
        let seen = page.rect.intersection(visible)
        guard !seen.isNull, !seen.isEmpty else { return nil }
        let centered = CGRect(
            x: seen.midX - bitmap.width / 2 - page.rect.minX,
            y: seen.midY - bitmap.height / 2 - page.rect.minY,
            width: bitmap.width,
            height: bitmap.height
        )
        let bounds = CGRect(origin: .zero, size: page.rect.size)
        let wanted = centered.intersection(bounds)
        guard !wanted.isNull, !wanted.isEmpty else { return nil }
        let minX = Int((wanted.minX * scale).rounded(.down))
        let minY = Int((wanted.minY * scale).rounded(.down))
        let maxX = min(Int((wanted.maxX * scale).rounded(.up)), Int((bounds.width * scale).rounded(.up)))
        let maxY = min(Int((wanted.maxY * scale).rounded(.up)), Int((bounds.height * scale).rounded(.up)))
        guard maxX > minX, maxY > minY else { return nil }
        let pixels = PixelRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        return RenderRequest(
            key: .detail(
                page: page.index,
                zoomMillis: Int((zoom * 1000).rounded()),
                scaleTag: Int((scale * 100).rounded()),
                pixels: pixels
            ),
            rect: pixels.rect(at: scale),
            pageSize: page.rect.size,
            pixelsPerPoint: scale
        )
    }
}
