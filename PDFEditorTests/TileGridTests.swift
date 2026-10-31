import CoreGraphics
@testable import PDFEditor
import XCTest

final class TileGridTests: XCTestCase {
    func testLayoutCentersNarrowerPagesAndStacksWithGap() {
        let layout = TileGrid.layout(pageSizes: [CGSize(width: 600, height: 800), CGSize(width: 400, height: 800)])
        XCTAssertEqual(layout.frames.count, 2)
        XCTAssertEqual(layout.frames[0].rect, CGRect(x: 16, y: 16, width: 600, height: 800))
        XCTAssertEqual(layout.frames[1].rect, CGRect(x: 116, y: 828, width: 400, height: 800))
        XCTAssertEqual(layout.content, CGSize(width: 632, height: 1644))
    }

    func testVisibleTilesCoverTheWindowAndOutsetAddsARing() {
        let layout = TileGrid.layout(pageSizes: [CGSize(width: 600, height: 800)])
        let level = TileLevel(zoom: 1, backingScale: 2)
        let viewport = CGRect(x: 0, y: 0, width: 800, height: 400)
        let visible = TileGrid.requests(frames: layout.frames, viewport: viewport, level: level, outset: 0)
        XCTAssertEqual(visible.count, 6)
        XCTAssertTrue(visible.allSatisfy { $0.key.page == 0 && $0.key.quality == .sharp })
        let edge = visible.first { $0.key.column == 2 }
        XCTAssertEqual(edge?.rect.width ?? 0, 88, accuracy: 0.001)

        let around = TileGrid.requests(frames: layout.frames, viewport: viewport, level: level, outset: level.tileSide)
        XCTAssertEqual(around.count, 9)
    }

    func testZoomedTilesKeepTheirScreenSize() {
        let layout = TileGrid.layout(pageSizes: [CGSize(width: 600, height: 800)])
        let level = TileLevel(zoom: 2, backingScale: 2)
        let viewport = CGRect(x: 16, y: 16, width: 256, height: 256)
        let tiles = TileGrid.requests(frames: layout.frames, viewport: viewport, level: level, outset: 0)
        XCTAssertEqual(tiles.count, 4)
        for tile in tiles {
            XCTAssertEqual(tile.rect.size, CGSize(width: 128, height: 128))
            XCTAssertEqual(tile.pixelsPerPoint, 4, accuracy: 0.001)
        }
    }

    func testPlanRendersPreviewBeforeSharpAndPrefetchLast() {
        let visible = [sample(column: 0)]
        let prefetch = RenderPlan.prefetch(from: [sample(column: 0), sample(column: 1)], excluding: visible)
        let jobs = RenderPlan.jobs(visible: visible, prefetch: prefetch, hasFallback: { _ in false })
        XCTAssertEqual(jobs.map(\.key.quality), [.preview, .sharp, .preview])
        XCTAssertEqual(jobs.map(\.key.column), [0, 0, 1])
        XCTAssertEqual(jobs[0].pixelsPerPoint, 1, accuracy: 0.001)
        XCTAssertEqual(jobs[1].pixelsPerPoint, 2, accuracy: 0.001)
    }

    func testRenderScalesThePageUpToTilePixels() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("pdfeditor-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        var box = CGRect(x: 0, y: 0, width: 100, height: 100)
        let consumer = try XCTUnwrap(CGDataConsumer(url: url as CFURL))
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &box, nil))
        context.beginPDFPage(nil)
        context.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        context.fill(box)
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 50, width: 100, height: 50))
        context.endPDFPage()
        context.closePDF()

        let file = try XCTUnwrap(PDFFile(url: url))
        let page = CGRect(x: 16, y: 16, width: 100, height: 100)
        let request = TileRequest(
            key: TileKey(page: 0, zoomMillis: 1500, scaleTag: 200, column: 0, row: 0, quality: .sharp),
            rect: page,
            pageRect: page,
            pixelsPerPoint: 3
        )
        let image = try XCTUnwrap(file.render(request, isCancelled: { false }))
        XCTAssertEqual(image.width, 300)
        XCTAssertEqual(image.height, 300)
        let topLeft = try average(XCTUnwrap(image.cropping(to: CGRect(x: 3, y: 3, width: 1, height: 1))))
        let bottomRight = try average(XCTUnwrap(image.cropping(to: CGRect(x: 296, y: 296, width: 1, height: 1))))
        XCTAssertTrue(topLeft.0 > 200 && topLeft.2 < 40, "top left was \(topLeft), expected red")
        XCTAssertTrue(bottomRight.2 > 200 && bottomRight.0 < 40, "bottom right was \(bottomRight), expected blue")
    }

    private func sample(column: Int) -> TileRequest {
        TileRequest(
            key: TileKey(page: 0, zoomMillis: 1000, scaleTag: 200, column: column, row: 0, quality: .sharp),
            rect: CGRect(x: 0, y: 0, width: 256, height: 256),
            pageRect: CGRect(x: 0, y: 0, width: 512, height: 256),
            pixelsPerPoint: 2
        )
    }

    private func key(_ page: Int) -> TileKey {
        TileKey(page: page, zoomMillis: 1000, scaleTag: 200, column: 0, row: 0, quality: .sharp)
    }

    private func solid(_ width: Int, _ height: Int) throws -> CGImage {
        let context = try XCTUnwrap(
            CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        return try XCTUnwrap(context.makeImage())
    }

    private func average(_ image: CGImage) throws -> (UInt8, UInt8, UInt8) {
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = try XCTUnwrap(
            CGContext(
                data: &pixel,
                width: 1,
                height: 1,
                bitsPerComponent: 8,
                bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return (pixel[0], pixel[1], pixel[2])
    }
}
