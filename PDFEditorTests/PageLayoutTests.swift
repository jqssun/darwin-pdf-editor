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

    private func request(_ rect: CGRect, pageSize: CGSize) -> RenderRequest {
        RenderRequest(
            key: .detail(page: 0, zoomMillis: 3000, scaleTag: 100, pixels: PixelRect(x: 0, y: 0, width: 1, height: 1)),
            rect: rect,
            pageSize: pageSize,
            pixelsPerPoint: 1
        )
    }
}
