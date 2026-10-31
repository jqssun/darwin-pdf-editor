import CoreGraphics
@testable import PDFEditor
import XCTest

final class BitmapBufferPoolTests: XCTestCase {
    func testCheckoutReusesSmallestDetachedBufferThatFits() throws {
        let pool = BitmapBufferPool()
        var largeImage: PooledImage? = try makePooledImage(
            pool: pool,
            width: 16,
            height: 1,
            bytesPerRow: 64,
            color: Pixel(blue: 9, green: 8, red: 7)
        )
        var smallImage: PooledImage? = try makePooledImage(
            pool: pool,
            width: 8,
            height: 1,
            bytesPerRow: 32,
            color: Pixel(blue: 9, green: 8, red: 7)
        )
        var mediumImage: PooledImage? = try makePooledImage(
            pool: pool,
            width: 12,
            height: 1,
            bytesPerRow: 48,
            color: Pixel(blue: 9, green: 8, red: 7)
        )
        let large = try XCTUnwrap(largeImage).address
        let small = try XCTUnwrap(smallImage).address
        let medium = try XCTUnwrap(mediumImage).address
        largeImage = nil
        smallImage = nil
        mediumImage = nil

        let lease = pool.checkout(width: 6, height: 1, bytesPerRow: 24)

        XCTAssertEqual(UInt(bitPattern: lease.data), small)
        XCTAssertNotEqual(UInt(bitPattern: lease.data), medium)
        XCTAssertNotEqual(UInt(bitPattern: lease.data), large)
    }

    func testCheckoutGrowsUndersizedBufferAndZeroesFullRequest() throws {
        let pool = BitmapBufferPool()
        _ = try makeDetachedImage(pool: pool, width: 1, height: 1, bytesPerRow: 4)

        let lease = pool.checkout(width: 4, height: 4, bytesPerRow: 16)

        XCTAssertEqual(lease.byteCount, 64)
        XCTAssertEqual(UInt(bitPattern: lease.data) % 16, 0)
        let bytes = lease.data.bindMemory(to: UInt8.self, capacity: lease.byteCount)
        XCTAssertTrue((0 ..< lease.byteCount).allSatisfy { bytes[$0] == 0 })
    }

    func testRetainedImageKeepsBufferOutOfPoolUntilProviderRelease() throws {
        let pool = BitmapBufferPool()
        let firstColor = Pixel(blue: 11, green: 22, red: 33)
        let secondColor = Pixel(blue: 44, green: 55, red: 66)
        var first: PooledImage? = try makePooledImage(
            pool: pool,
            width: 4,
            height: 4,
            bytesPerRow: 16,
            color: firstColor
        )
        let firstAddress = try XCTUnwrap(first).address

        let second = try makePooledImage(
            pool: pool,
            width: 4,
            height: 4,
            bytesPerRow: 16,
            color: secondColor
        )

        XCTAssertNotEqual(second.address, firstAddress)
        XCTAssertEqual(try pixel(in: XCTUnwrap(first).image), firstColor)

        first = nil
        let third = try makePooledImage(
            pool: pool,
            width: 4,
            height: 4,
            bytesPerRow: 16,
            color: Pixel(blue: 77, green: 88, red: 99)
        )

        XCTAssertEqual(third.address, firstAddress)
        XCTAssertNotEqual(third.address, second.address)
        XCTAssertEqual(try pixel(in: second.image), secondColor)
    }

    func testLeaseWithoutAnImageReturnsItsBuffer() throws {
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

    func testStressRetainedImagesNeverAliasAcrossSizesAndReleaseOrder() throws {
        let pool = BitmapBufferPool()
        let widths = [1, 2, 5, 3, 8, 4]
        let heights = [3, 1, 2, 7, 4, 5]
        var retained: [PooledImage] = []

        for index in 0 ..< 96 {
            let width = widths[index % widths.count]
            let height = heights[index % heights.count]
            let bytesPerRow = width * 4 + (index.isMultiple(of: 2) ? 0 : 4)
            let color = Pixel(
                blue: UInt8((index * 37) % 256),
                green: UInt8((index * 67 + 3) % 256),
                red: UInt8((index * 97 + 5) % 256)
            )
            let image = try makePooledImage(
                pool: pool,
                width: width,
                height: height,
                bytesPerRow: bytesPerRow,
                color: color
            )
            for active in retained {
                XCTAssertNotEqual(image.address, active.address)
            }
            retained.append(image)

            if retained.count == 9 {
                let removed = retained.remove(at: (index * 7) % retained.count)
                XCTAssertEqual(try pixel(in: removed.image), removed.color)
            }
            if index.isMultiple(of: 4) {
                for active in retained {
                    XCTAssertEqual(try pixel(in: active.image), active.color)
                }
            }
        }

        while !retained.isEmpty {
            let removed = retained.remove(at: retained.count / 2)
            XCTAssertEqual(try pixel(in: removed.image), removed.color)
        }
    }

    func testNativeRenderHonorsCancellationBeforeDrawing() throws {
        try withRedPDF { file in
            let image = file.render(request(width: 8, height: 8), isCancelled: { true })
            XCTAssertNil(image)
        }
    }

    func testPDFRenderingStressRetainsImagesAcrossSizesAndQualities() throws {
        try withRedPDF { file in
            let sizes = [(1, 1), (3, 2), (7, 5), (2, 9), (8, 4), (5, 3)]
            var retained: [CGImage] = []
            let expectedRed = Pixel(blue: 0, green: 38, red: 255)

            for index in 0 ..< 60 {
                let (width, height) = sizes[index % sizes.count]
                let quality: TileQuality = index.isMultiple(of: 3) ? .preview : .sharp
                let image = try XCTUnwrap(
                    file.render(request(width: width, height: height, quality: quality), isCancelled: { false })
                )
                XCTAssertEqual(
                    try pixel(in: image, byteOffset: (height / 2) * image.bytesPerRow + (width / 2) * 4),
                    expectedRed
                )
                retained.append(image)
                if retained.count == 8 {
                    retained.remove(at: (index * 5) % retained.count)
                }
            }

            while !retained.isEmpty {
                let image = retained.remove(at: retained.count / 2)
                let offset = (image.height / 2) * image.bytesPerRow + (image.width / 2) * 4
                XCTAssertEqual(try pixel(in: image, byteOffset: offset), expectedRed)
            }
        }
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

    private func request(width: Int, height: Int, quality: TileQuality = .sharp) -> TileRequest {
        let rect = CGRect(x: 1, y: 1, width: width, height: height)
        return TileRequest(
            key: TileKey(page: 0, zoomMillis: 1000, scaleTag: 100, column: 0, row: 0, quality: quality),
            rect: rect,
            pageRect: CGRect(x: 0, y: 0, width: 16, height: 16),
            pixelsPerPoint: 1
        )
    }

    private func withRedPDF(_ body: (PDFFile) throws -> Void) throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("pdfeditor-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        var box = CGRect(x: 0, y: 0, width: 16, height: 16)
        let consumer = try XCTUnwrap(CGDataConsumer(url: url as CFURL))
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &box, nil))
        context.beginPDFPage(nil)
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(box)
        context.endPDFPage()
        context.closePDF()
        let file = try XCTUnwrap(PDFFile(url: url))
        try body(file)
    }
}
