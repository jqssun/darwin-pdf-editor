import CoreGraphics

struct PageFrame {
    var index: Int
    var rect: CGRect
}

struct Layout {
    var frames: [PageFrame]
    var content: CGSize
}

enum PageLayout {
    static let margin: CGFloat = 16
    static let gap: CGFloat = 12
    static let minZoom: CGFloat = 0.25
    static let maxZoom: CGFloat = 5

    static func clamp(_ zoom: CGFloat) -> CGFloat {
        min(maxZoom, max(minZoom, zoom))
    }

    static func layout(pageSizes: [CGSize], zoom: CGFloat) -> Layout {
        let widest = (pageSizes.map(\.width).max() ?? 0) * zoom
        let contentWidth = (widest + margin * 2).rounded()
        var frames: [PageFrame] = []
        frames.reserveCapacity(pageSizes.count)
        var y = margin
        for (index, size) in pageSizes.enumerated() {
            let scaled = CGSize(width: size.width * zoom, height: size.height * zoom)
            let x = ((contentWidth - scaled.width) / 2).rounded(.down)
            frames.append(PageFrame(index: index, rect: CGRect(origin: CGPoint(x: x, y: y), size: scaled)))
            y += scaled.height.rounded(.up) + gap
        }
        guard !frames.isEmpty else { return Layout(frames: [], content: .zero) }
        return Layout(frames: frames, content: CGSize(width: contentWidth, height: y - gap + margin))
    }

    static func intersectingFrames(_ frames: [PageFrame], region: CGRect) -> [PageFrame] {
        guard !frames.isEmpty, !region.isNull, !region.isEmpty else { return [] }
        var intersecting: [PageFrame] = []
        for frame in frames[_first(frames) { $0.maxY > region.minY }...] {
            if frame.rect.minY >= region.maxY { break }
            if frame.rect.intersects(region) {
                intersecting.append(frame)
            }
        }
        return intersecting
    }

    static func frameIndex(containingY y: CGFloat, frames: [PageFrame]) -> Int? {
        let index = _first(frames) { $0.maxY >= y }
        return index < frames.count ? index : nil
    }

    /// binary search
    private static func _first(_ frames: [PageFrame], where test: (CGRect) -> Bool) -> Int {
        var lower = 0
        var upper = frames.count
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if test(frames[middle].rect) {
                upper = middle
            } else {
                lower = middle + 1
            }
        }
        return lower
    }
}
