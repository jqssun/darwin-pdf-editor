import CoreGraphics
@testable import PDFEditor
import XCTest

final class TileCacheTests: XCTestCase {
    func testExactReadUpdatesRecencyBeforeCostBoundedEviction() throws {
        let cache = TileCache(budgetBytes: 192)
        let first = key(column: 0)
        let second = key(column: 1)
        let third = key(column: 2)
        let firstImage = try makeImage()

        cache.insert(firstImage, for: first)
        try cache.insert(makeImage(), for: second)
        try cache.insert(makeImage(), for: third)
        XCTAssertIdentical(cache.image(forExact: first), firstImage)

        try cache.insert(makeImage(), for: key(column: 3))

        XCTAssertIdentical(cache.image(forExact: first), firstImage)
        XCTAssertNil(cache.image(forExact: second))
        XCTAssertNotNil(cache.image(forExact: third))
        XCTAssertNotNil(cache.image(forExact: key(column: 3)))
    }

    func testPreviewFallbackReadUpdatesRecencyBeforeEviction() throws {
        let cache = TileCache(budgetBytes: 192)
        let sharp = key(column: 0)
        let preview = key(column: 0, quality: .preview)
        let second = key(column: 1)
        let previewImage = try makeImage()

        cache.insert(previewImage, for: preview)
        try cache.insert(makeImage(), for: second)
        try cache.insert(makeImage(), for: key(column: 2))
        XCTAssertIdentical(cache.image(for: sharp), previewImage)

        try cache.insert(makeImage(), for: key(column: 3))

        XCTAssertIdentical(cache.image(for: sharp), previewImage)
        XCTAssertNil(cache.image(forExact: second))
        XCTAssertNotNil(cache.image(forExact: key(column: 2)))
        XCTAssertNotNil(cache.image(forExact: key(column: 3)))
    }

    func testSharpInsertionRemovesPreviewAndReleasesItsCost() throws {
        let cache = TileCache(budgetBytes: 192)
        let retained = key(column: 0)
        let sharp = key(column: 1)
        let preview = key(column: 1, quality: .preview)

        try cache.insert(makeImage(), for: retained)
        try cache.insert(makeImage(), for: preview)
        try cache.insert(makeImage(), for: sharp)
        XCTAssertNil(cache.image(forExact: preview))

        try cache.insert(makeImage(), for: key(column: 2))

        XCTAssertNotNil(cache.image(forExact: retained))
        XCTAssertNotNil(cache.image(forExact: sharp))
        XCTAssertNotNil(cache.image(forExact: key(column: 2)))
    }

    func testDuplicateSharpInsertionRemovesPreviewAndReleasesItsCost() throws {
        let cache = TileCache(budgetBytes: 192)
        let retained = key(column: 0)
        let sharp = key(column: 1)
        let preview = key(column: 1, quality: .preview)

        try cache.insert(makeImage(), for: retained)
        try cache.insert(makeImage(), for: sharp)
        try cache.insert(makeImage(), for: preview)
        try cache.insert(makeImage(), for: sharp)
        XCTAssertNil(cache.image(forExact: preview))

        try cache.insert(makeImage(), for: key(column: 2))

        XCTAssertNotNil(cache.image(forExact: retained))
        XCTAssertNotNil(cache.image(forExact: sharp))
        XCTAssertNotNil(cache.image(forExact: key(column: 2)))
    }

    func testRemoveLevelsKeepsOnlyListedLevelsAndReleasesEvictedCost() throws {
        let cache = TileCache(budgetBytes: 256)
        let current = key(column: 0)
        let backdrop = key(column: 1, zoomMillis: 2000)
        let oldZoom = key(column: 2, zoomMillis: 1100, quality: .preview)
        let oldScale = key(column: 3, scaleTag: 100)

        try cache.insert(makeImage(), for: current)
        try cache.insert(makeImage(), for: backdrop)
        try cache.insert(makeImage(), for: oldZoom)
        try cache.insert(makeImage(), for: oldScale)
        cache.removeLevels(except: [current.level, backdrop.level])

        XCTAssertNotNil(cache.image(forExact: current))
        XCTAssertNotNil(cache.image(forExact: backdrop))
        XCTAssertNil(cache.image(forExact: oldZoom))
        XCTAssertNil(cache.image(forExact: oldScale))

        try cache.insert(makeImage(), for: key(column: 4))
        try cache.insert(makeImage(), for: key(column: 5))

        XCTAssertNotNil(cache.image(forExact: current))
        XCTAssertNotNil(cache.image(forExact: backdrop))
        XCTAssertNotNil(cache.image(forExact: key(column: 4)))
        XCTAssertNotNil(cache.image(forExact: key(column: 5)))
    }

    private func key(
        column: Int,
        zoomMillis: Int = 1_000,
        scaleTag: Int = 200,
        quality: TileQuality = .sharp
    ) -> TileKey {
        TileKey(
            page: 0,
            zoomMillis: zoomMillis,
            scaleTag: scaleTag,
            column: column,
            row: 0,
            quality: quality
        )
    }

    private func makeImage() throws -> CGImage {
        let context = try XCTUnwrap(
            CGContext(
                data: nil,
                width: 4,
                height: 4,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        return try XCTUnwrap(context.makeImage())
    }
}
