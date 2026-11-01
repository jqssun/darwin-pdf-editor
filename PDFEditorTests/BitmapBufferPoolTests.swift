import CoreGraphics
@testable import PDFEditor
import XCTest

final class BitmapBufferPoolTests: XCTestCase {
    func testCheckoutGrowsUndersizedBufferAndZeroesFullRequest() throws {
        let pool = BitmapBufferPool()
        _ = try makeDetachedImage(pool: pool, width: 1, height: 1, bytesPerRow: 4)

        let lease = pool.checkout(width: 4, height: 4, bytesPerRow: 16)

        XCTAssertEqual(lease.byteCount, 64)
        XCTAssertEqual(UInt(bitPattern: lease.data) % 16, 0)
        let bytes = lease.data.bindMemory(to: UInt8.self, capacity: lease.byteCount)
        XCTAssertTrue((0 ..< lease.byteCount).allSatisfy { bytes[$0] == 0 })
    }

    func testLeaseWithoutAnImageReturnsItsBuffer() {
        let pool = BitmapBufferPool()
        let address: UInt
        do {
            let lease = pool.checkout(width: 3, height: 2, bytesPerRow: 12)
            address = UInt(bitPattern: lease.data)
            XCTAssertNotNil(lease.makeContext())
        }

        let next = pool.checkout(width: 3, height: 2, bytesPerRow: 12)

        XCTAssertEqual(UInt(bitPattern: next.data), address)
    }

    private struct Pixel: Equatable {
        let blue: UInt8
        let green: UInt8
        let red: UInt8
        let alpha: UInt8

        init(blue: UInt8, green: UInt8, red: UInt8, alpha: UInt8 = 255) {
            self.blue = blue
            self.green = green
            self.red = red
            self.alpha = alpha
        }
    }

    private struct PooledImage {
        let image: CGImage
        let address: UInt
        let color: Pixel
    }

    private func makeDetachedImage(
        pool: BitmapBufferPool,
        width: Int,
        height: Int,
        bytesPerRow: Int
    ) throws -> UInt {
        var result: PooledImage? = try makePooledImage(
            pool: pool,
            width: width,
            height: height,
            bytesPerRow: bytesPerRow,
            color: Pixel(blue: 9, green: 8, red: 7)
        )
        let address = try XCTUnwrap(result).address
        result = nil
        return address
    }

    private func makePooledImage(
        pool: BitmapBufferPool,
        width: Int,
        height: Int,
        bytesPerRow: Int,
        color: Pixel
    ) throws -> PooledImage {
        let lease = pool.checkout(width: width, height: height, bytesPerRow: bytesPerRow)
        let context = try XCTUnwrap(lease.makeContext())
        let contextData = try XCTUnwrap(context.data)
        let bytes = contextData.bindMemory(to: UInt8.self, capacity: bytesPerRow * height)
        for row in 0 ..< height {
            for column in 0 ..< width {
                let offset = row * bytesPerRow + column * 4
                bytes[offset] = color.blue
                bytes[offset + 1] = color.green
                bytes[offset + 2] = color.red
                bytes[offset + 3] = 255
            }
        }
        let image = try XCTUnwrap(lease.finish())
        return PooledImage(image: image, address: UInt(bitPattern: lease.data), color: color)
    }

    private func pixel(in image: CGImage, byteOffset: Int = 0) throws -> Pixel {
        let data = try XCTUnwrap(image.dataProvider?.data)
        XCTAssertGreaterThanOrEqual(CFDataGetLength(data), byteOffset + 4)
        let bytes = CFDataGetBytePtr(data)!.advanced(by: byteOffset)
        return Pixel(blue: bytes[0], green: bytes[1], red: bytes[2], alpha: bytes[3])
    }

    private func request(width: Int, height: Int, thumbnail: Bool = false) -> RenderRequest {
        let pixels = PixelRect(x: 1, y: 1, width: width, height: height)
        return RenderRequest(
            key: thumbnail ? .thumbnail(page: 0) : .detail(page: 0, zoomMillis: 1000, scaleTag: 100, pixels: pixels),
            rect: CGRect(x: 1, y: 1, width: width, height: height),
            pageSize: CGSize(width: 16, height: 16),
            pixelsPerPoint: 1
        )
    }
}
