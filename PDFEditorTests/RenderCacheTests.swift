import CoreGraphics
@testable import PDFEditor
import XCTest

final class RenderCacheTests: XCTestCase {
    func testReadUpdatesRecencyBeforeCostBoundedEviction() throws {
        let cache = RenderCache(budgetBytes: 192)
        let firstImage = try makeImage()

        cache.insert(firstImage, for: .thumbnail(page: 0))
        try cache.insert(makeImage(), for: .thumbnail(page: 1))
        try cache.insert(makeImage(), for: .thumbnail(page: 2))
        XCTAssertIdentical(cache.image(for: .thumbnail(page: 0)), firstImage)

        try cache.insert(makeImage(), for: .thumbnail(page: 3))

        XCTAssertIdentical(cache.image(for: .thumbnail(page: 0)), firstImage)
        XCTAssertNil(cache.image(for: .thumbnail(page: 1)))
        XCTAssertNotNil(cache.image(for: .thumbnail(page: 2)))
        XCTAssertNotNil(cache.image(for: .thumbnail(page: 3)))
    }

    func testRemoveAllWhereReleasesEvictedCost() throws {
        let cache = RenderCache(budgetBytes: 192)
        let stale = detail(zoomMillis: 2000)
        let current = detail(zoomMillis: 1000)

        try cache.insert(makeImage(), for: .thumbnail(page: 0))
        try cache.insert(makeImage(), for: stale)
        try cache.insert(makeImage(), for: current)
        cache.removeAll { key in
            guard case let .detail(_, zoomMillis, _, _) = key else { return false }
            return zoomMillis != 1000
        }

        XCTAssertNil(cache.image(for: stale))
        try cache.insert(makeImage(), for: .thumbnail(page: 1))
        XCTAssertNotNil(cache.image(for: .thumbnail(page: 0)))
        XCTAssertNotNil(cache.image(for: current))
        XCTAssertNotNil(cache.image(for: .thumbnail(page: 1)))
    }

    private func detail(zoomMillis: Int) -> RenderKey {
        .detail(page: 0, zoomMillis: zoomMillis, scaleTag: 200, pixels: PixelRect(x: 0, y: 0, width: 4, height: 4))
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
