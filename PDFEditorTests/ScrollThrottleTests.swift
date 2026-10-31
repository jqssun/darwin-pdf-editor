import CoreGraphics
@testable import PDFEditor
import XCTest

final class ScrollThrottleTests: XCTestCase {
    private let region = CGRect(x: 0, y: 1000, width: 800, height: 600)

    func testUnmeasuredPageIsNeverHeldBack() {
        var throttle = ScrollThrottle()
        throttle.beginDrag(pages: [0], at: 10)
        XCTAssertEqual(throttle.target(for: 0, around: region, at: 10), region)
    }

    func testPageWaitsForItsSlowestRenderSinceLastRedraw() {
        var throttle = ScrollThrottle()
        throttle.rendered(page: 0, duration: 0.2)
        throttle.rendered(page: 0, duration: 0.1)
        throttle.beginDrag(pages: [0], at: 10)
        XCTAssertNil(throttle.target(for: 0, around: region, at: 10.15))
        XCTAssertNotNil(throttle.target(for: 0, around: region, at: 10.25))
    }

    func testTargetLeadsByVelocityTimesRenderTime() throws {
        var throttle = ScrollThrottle()
        throttle.rendered(page: 0, duration: 0.5)
        throttle.beginDrag(pages: [], at: 10)
        throttle.scrolled(to: CGPoint(x: 0, y: 1000), at: 10)
        throttle.scrolled(to: CGPoint(x: 0, y: 1100), at: 10.1)

        let target = try XCTUnwrap(throttle.target(for: 0, around: region, at: 10.1))
        XCTAssertEqual(target.minY, 1500, accuracy: 0.001)
    }

    func testForgettingPageDropsItsBudget() {
        var throttle = ScrollThrottle()
        throttle.rendered(page: 0, duration: 1)
        throttle.beginDrag(pages: [0], at: 10)
        throttle.forget(page: 0)
        XCTAssertEqual(throttle.target(for: 0, around: region, at: 10), region)
    }
}
