import CoreGraphics
@testable import PDFEditor
import XCTest

final class PageLayoutTests: XCTestCase {
    func testLayoutBakesZoomAndKeepsSpacingInViewPoints() {
        let layout = PageLayout.layout(pageSizes: [CGSize(width: 600, height: 800), CGSize(width: 400, height: 800)], zoom: 2)
        XCTAssertEqual(layout.frames[0].rect, CGRect(x: 16, y: 16, width: 1200, height: 1600))
        XCTAssertEqual(layout.frames[1].rect, CGRect(x: 216, y: 1628, width: 800, height: 1600))
        XCTAssertEqual(layout.content, CGSize(width: 1232, height: 3244))
    }

    func testDetailIsCenteredOnVisiblePartClippedToPageAndPixelAligned() throws {
        let page = PageFrame(index: 4, rect: CGRect(x: 16, y: 16, width: 1200, height: 1600))
        let visible = CGRect(x: 0, y: 400, width: 800, height: 600)
        let request = try XCTUnwrap(
            RenderRequest.detail(page: page, visible: visible, bitmap: CGSize(width: 900, height: 900), zoom: 2, scale: 2)
        )

        XCTAssertEqual(
            request.key,
            .detail(page: 4, zoomMillis: 2000, scaleTag: 200, pixels: PixelRect(x: 0, y: 468, width: 1684, height: 1800))
        )
        XCTAssertEqual(request.rect, CGRect(x: 0, y: 234, width: 842, height: 900))
        XCTAssertEqual(request.pageSize, page.rect.size)
        XCTAssertEqual(request.pixelsPerPoint, 2)
    }

    func testDetailIsNilForOffscreenPage() {
        let page = PageFrame(index: 0, rect: CGRect(x: 16, y: 16, width: 600, height: 800))
        XCTAssertNil(RenderRequest.detail(
            page: page,
            visible: CGRect(x: 0, y: 900, width: 800, height: 600),
            bitmap: CGSize(width: 900, height: 900),
            zoom: 1,
            scale: 2
        ))
    }

    func testThumbnailFitsBoxAtBackingScale() {
        let request = RenderRequest.thumbnail(page: 3, size: CGSize(width: 600, height: 800), scale: 2)
        XCTAssertEqual(request.key, .thumbnail(page: 3))
        XCTAssertEqual(request.rect.width * request.pixelsPerPoint, 724, accuracy: 0.001)
        XCTAssertLessThanOrEqual(request.rect.height * request.pixelsPerPoint, 1024)
    }

    func testRenderScalesZoomedPageUpToBitmapPixels() throws {
        let file = try XCTUnwrap(PDFFile(data: Data(contentsOf: makeSplitPDF())))
        let pageSize = CGSize(width: 300, height: 300)
        let whole = try XCTUnwrap(file.render(request(CGRect(origin: .zero, size: pageSize), pageSize: pageSize), isCancelled: { false }))
        XCTAssertEqual(whole.width, 300)
        XCTAssertEqual(whole.height, 300)
        let topLeft = try average(XCTUnwrap(whole.cropping(to: CGRect(x: 3, y: 3, width: 1, height: 1))))
        let bottomRight = try average(XCTUnwrap(whole.cropping(to: CGRect(x: 296, y: 296, width: 1, height: 1))))
        XCTAssertTrue(topLeft.0 > 200 && topLeft.2 < 40, "top left was \(topLeft), expected red")
        XCTAssertTrue(bottomRight.2 > 200 && bottomRight.0 < 40, "bottom right was \(bottomRight), expected blue")

        let lower = try XCTUnwrap(file.render(
            request(CGRect(x: 0, y: 160, width: 300, height: 140), pageSize: pageSize),
            isCancelled: { false }
        ))
        let lowerColor = try average(lower)
        XCTAssertTrue(lowerColor.2 > 200 && lowerColor.0 < 40, "lower half was \(lowerColor), expected blue")
    }

    private func request(_ rect: CGRect, pageSize: CGSize) -> RenderRequest {
        RenderRequest(
            key: .detail(page: 0, zoomMillis: 3000, scaleTag: 100, pixels: PixelRect(x: 0, y: 0, width: 1, height: 1)),
            rect: rect,
            pageSize: pageSize,
            pixelsPerPoint: 1
        )
    }

    private func makeSplitPDF() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("pdfeditor-\(UUID().uuidString).pdf")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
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
        return url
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
