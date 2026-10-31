import CoreGraphics
import Foundation

enum TileQuality: Hashable {
    case preview
    case sharp
}

/// zoom in thousandths, backing scale in hundredths
struct TileLevel: Hashable {
    var zoomMillis: Int
    var scaleTag: Int

    var zoom: CGFloat {
        CGFloat(zoomMillis) / 1000
    }

    var pixelsPerPoint: CGFloat {
        zoom * CGFloat(scaleTag) / 100
    }

    var tileSide: CGFloat {
        TileGrid.tileLength / zoom
    }
}

extension TileLevel {
    init(zoom: CGFloat, backingScale: CGFloat) {
        self.init(zoomMillis: Int((zoom * 1000).rounded()), scaleTag: Int((backingScale * 100).rounded()))
    }
}

struct TileKey: Hashable {
    var page: Int
    var zoomMillis: Int
    var scaleTag: Int
    var column: Int
    var row: Int
    var quality: TileQuality

    var level: TileLevel {
        TileLevel(zoomMillis: zoomMillis, scaleTag: scaleTag)
    }
}

struct PageFrame {
    var index: Int
    var rect: CGRect
}

struct Layout {
    var frames: [PageFrame]
    var content: CGSize
}

struct TileRequest {
    var key: TileKey
    var rect: CGRect
    var pageRect: CGRect
    var pixelsPerPoint: CGFloat

    func with(quality: TileQuality) -> TileRequest {
        guard quality != key.quality else { return self }
        var copy = self
        copy.key.quality = quality
        if quality == .preview {
            copy.pixelsPerPoint *= 0.5
        }
        return copy
    }
}

enum TileGrid {
    static let margin: CGFloat = 16
    static let gap: CGFloat = 12
    static let tileLength: CGFloat = 256
    static let minZoom: CGFloat = 0.25
    static let maxZoom: CGFloat = 5

    static func clamp(_ zoom: CGFloat) -> CGFloat {
        min(maxZoom, max(minZoom, zoom))
    }

    /// PDF points regardless of zoom
    static func layout(pageSizes: [CGSize]) -> Layout {
        let widest = pageSizes.map(\.width).max() ?? 0
        let contentWidth = widest + margin * 2
        var frames: [PageFrame] = []
        frames.reserveCapacity(pageSizes.count)
        var y = margin
        for (index, size) in pageSizes.enumerated() {
            let x = (contentWidth - size.width) / 2
            frames.append(PageFrame(index: index, rect: CGRect(origin: CGPoint(x: x, y: y), size: size)))
            y += size.height + gap
        }
        guard !frames.isEmpty else { return Layout(frames: [], content: .zero) }
        return Layout(frames: frames, content: CGSize(width: contentWidth, height: y - gap + margin))
    }

    static func intersectingFrames(_ frames: [PageFrame], region: CGRect) -> [PageFrame] {
        guard !frames.isEmpty, !region.isNull, !region.isEmpty else { return [] }
        var lower = 0
        var upper = frames.count
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if frames[middle].rect.maxY <= region.minY {
                lower = middle + 1
            } else {
                upper = middle
            }
        }

        var intersecting: [PageFrame] = []
        for frame in frames[lower...] {
            if frame.rect.minY >= region.maxY { break }
            if frame.rect.intersects(region) {
                intersecting.append(frame)
            }
        }
        return intersecting
    }

    static func frameIndex(containingY y: CGFloat, frames: [PageFrame]) -> Int? {
        var lower = 0
        var upper = frames.count
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if frames[middle].rect.maxY < y {
                lower = middle + 1
            } else {
                upper = middle
            }
        }
        return lower < frames.count ? lower : nil
    }

    static func requests(
        frames: [PageFrame],
        viewport: CGRect,
        level: TileLevel,
        outset: CGFloat
    ) -> [TileRequest] {
        guard viewport.width > 0, viewport.height > 0, level.zoomMillis > 0 else { return [] }
        let region = viewport.insetBy(dx: -outset, dy: -outset)
        var tiles: [TileRequest] = []
        for frame in intersectingFrames(frames, region: region) {
            appendTiles(frame: frame, region: region, level: level, to: &tiles)
        }
        return tiles
    }

    private static func appendTiles(
        frame: PageFrame,
        region: CGRect,
        level: TileLevel,
        to tiles: inout [TileRequest]
    ) {
        let overlap = frame.rect.intersection(region)
        guard !overlap.isNull else { return }
        let side = level.tileSide
        let startColumn = max(0, Int(floor((overlap.minX - frame.rect.minX) / side)))
        let startRow = max(0, Int(floor((overlap.minY - frame.rect.minY) / side)))
        let lastColumn = min(lastIndex(frame.rect.width, side), Int(floor((overlap.maxX - frame.rect.minX - 0.001) / side)))
        let lastRow = min(lastIndex(frame.rect.height, side), Int(floor((overlap.maxY - frame.rect.minY - 0.001) / side)))
        guard lastColumn >= startColumn, lastRow >= startRow else { return }

        for row in startRow ... lastRow {
            for column in startColumn ... lastColumn {
                let origin = CGPoint(
                    x: frame.rect.minX + CGFloat(column) * side,
                    y: frame.rect.minY + CGFloat(row) * side
                )
                let rect = CGRect(origin: origin, size: CGSize(width: side, height: side)).intersection(frame.rect)
                guard !rect.isNull, rect.width * level.pixelsPerPoint >= 1, rect.height * level.pixelsPerPoint >= 1 else { continue }
                let key = TileKey(
                    page: frame.index,
                    zoomMillis: level.zoomMillis,
                    scaleTag: level.scaleTag,
                    column: column,
                    row: row,
                    quality: .sharp
                )
                tiles.append(TileRequest(key: key, rect: rect, pageRect: frame.rect, pixelsPerPoint: level.pixelsPerPoint))
            }
        }
    }

    private static func lastIndex(_ length: CGFloat, _ side: CGFloat) -> Int {
        Int(floor((length - 0.001) / side))
    }
}
