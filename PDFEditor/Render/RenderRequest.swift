import CoreGraphics

struct PixelRect: Hashable {
    var x: Int
    var y: Int
    var width: Int
    var height: Int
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
    var space = CGDisplayCopyColorSpace(CGMainDisplayID())
}

protocol PageRendering: AnyObject, Sendable {
    func render(_ request: RenderRequest, isCancelled: @Sendable () -> Bool) -> CGImage?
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
            rect: CGRect(
                x: CGFloat(pixels.x) / scale,
                y: CGFloat(pixels.y) / scale,
                width: CGFloat(pixels.width) / scale,
                height: CGFloat(pixels.height) / scale
            ),
            pageSize: page.rect.size,
            pixelsPerPoint: scale
        )
    }
}
