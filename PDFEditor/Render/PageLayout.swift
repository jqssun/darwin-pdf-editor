import CoreGraphics

struct PageFrame: Equatable {
    var index: Int
    var rect: CGRect
    var row: CGRect

    func origin(end: Bool, in viewport: CGSize) -> CGPoint {
        let band = row.insetBy(dx: -PageLayout.margin, dy: -PageLayout.margin)
        return end ? CGPoint(x: band.maxX - viewport.width, y: band.maxY - viewport.height) : band.origin
    }
}

struct Layout {
    var frames: [PageFrame]
    var content: CGSize
}

extension [PageFrame] {
    subscript(page page: Int) -> PageFrame? {
        guard let first = first?.index, indices.contains(page - first) else { return nil }
        return self[page - first]
    }
}

enum PageLayout {
    static let margin: CGFloat = 16
    static let gap: CGFloat = 12
    static let minZoom: CGFloat = 0.25
    static let maxZoom: CGFloat = 5

    static func clamp(_ zoom: CGFloat) -> CGFloat {
        min(maxZoom, max(minZoom, zoom))
    }

    static func rows(count: Int, display: PageDisplay) -> [Range<Int>] {
        guard display == .twoPages else { return (0 ..< count).map { $0 ..< $0 + 1 } }
        return stride(from: -1, to: count, by: 2).map { max($0, 0) ..< min($0 + 2, count) }
    }

    static func span(_ sizes: ArraySlice<CGSize>) -> CGSize {
        CGSize(width: sizes.reduce(0) { $0 + $1.width }, height: sizes.map(\.height).max() ?? 0)
    }

    static func layout(pageSizes: [CGSize], rows: ArraySlice<Range<Int>>, zoom: CGFloat) -> Layout {
        let extents = rows.map { row in
            let size = span(pageSizes[row])
            return CGSize(width: size.width * zoom + _gaps(row), height: size.height * zoom)
        }
        let contentWidth = ((extents.map(\.width).max() ?? 0) + margin * 2).rounded()
        var frames: [PageFrame] = []
        frames.reserveCapacity(rows.reduce(0) { $0 + $1.count })
        var y = margin
        for (row, extent) in zip(rows, extents) {
            var x = ((contentWidth - extent.width) / 2).rounded(.down)
            let band = CGRect(origin: CGPoint(x: x, y: y), size: extent)
            for index in row {
                let size = CGSize(width: pageSizes[index].width * zoom, height: pageSizes[index].height * zoom)
                let origin = CGPoint(x: x.rounded(.down), y: y + ((extent.height - size.height) / 2).rounded(.down))
                frames.append(PageFrame(index: index, rect: CGRect(origin: origin, size: size), row: band))
                x += size.width + gap
            }
            y += extent.height.rounded(.up) + gap
        }
        guard !frames.isEmpty else { return Layout(frames: [], content: .zero) }
        return Layout(frames: frames, content: CGSize(width: contentWidth, height: y - gap + margin))
    }

    static func fitWidth(pageSizes: [CGSize], rows: [Range<Int>], in viewport: CGSize) -> CGFloat? {
        rows.compactMap { _fit(span(pageSizes[$0]).width, room: viewport.width - margin * 2 - _gaps($0)) }.min()
    }

    static func fitPage(pageSizes: [CGSize], row: Range<Int>, in viewport: CGSize) -> CGFloat? {
        let size = span(pageSizes[row])
        guard let width = _fit(size.width, room: viewport.width - margin * 2 - _gaps(row)),
              let height = _fit(size.height, room: viewport.height - margin * 2) else { return nil }
        return min(width, height)
    }

    static func intersectingFrames(_ frames: [PageFrame], region: CGRect) -> [PageFrame] {
        guard !frames.isEmpty, !region.isNull, !region.isEmpty else { return [] }
        var intersecting: [PageFrame] = []
        for frame in frames[_first(frames) { $0.row.maxY > region.minY }...] {
            if frame.row.minY >= region.maxY { break }
            if frame.rect.intersects(region) {
                intersecting.append(frame)
            }
        }
        return intersecting
    }

    static func frameIndex(at point: CGPoint, frames: [PageFrame]) -> Int? {
        guard !frames.isEmpty else { return nil }
        let hit = frames[min(_first(frames) { point.y <= $0.row.maxY + gap / 2 }, frames.count - 1)].row
        let row = frames.indices[_first(frames) { $0.row.maxY >= hit.maxY }...].prefix { frames[$0].row == hit }
        return row.first { point.x < frames[$0].rect.maxX + gap / 2 } ?? row.last
    }

    private static func _fit(_ length: CGFloat, room: CGFloat) -> CGFloat? {
        length > 0 && room > 0 ? room / length.rounded(.up) : nil
    }

    private static func _gaps(_ row: Range<Int>) -> CGFloat {
        gap * CGFloat(row.count - 1)
    }

    private static func _first(_ frames: [PageFrame], where test: (PageFrame) -> Bool) -> Int {
        var lower = 0
        var upper = frames.count
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if test(frames[middle]) {
                upper = middle
            } else {
                lower = middle + 1
            }
        }
        return lower
    }
}
