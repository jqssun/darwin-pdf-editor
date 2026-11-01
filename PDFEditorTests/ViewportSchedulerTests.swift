import CoreGraphics
@testable import PDFEditor
import XCTest

final class ViewportSchedulerTests: XCTestCase {
    func testJobsRunInListedOrder() async {
        let renderer = ControlledRenderer()
        let scheduler = ViewportScheduler(renderer: renderer, cache: RenderStore())

        scheduler.note([job(0), job(1), job(2, visible: false)]) { _, _ in }
        await scheduler.waitForIdle()

        XCTAssertEqual(renderer.startedKeys, [key(0), key(1), key(2)])
    }

    func testDuplicateKeysAreSubmittedOnce() async {
        let renderer = ControlledRenderer()
        let scheduler = ViewportScheduler(renderer: renderer, cache: RenderStore())

        scheduler.note([job(0), job(0), job(0, visible: false)]) { _, _ in }
        await scheduler.waitForIdle()

        XCTAssertEqual(renderer.startedKeys, [key(0)])
    }

    func testReplacingViewportDropsQueuedWorkButFinishesInFlightRender() async {
        let started = expectation(description: "old job started")
        let gate = RenderGate()
        let renderer = ControlledRenderer { request in
            if request.key == .thumbnail(page: 0) {
                started.fulfill()
                gate.wait()
            }
            return makeTestImage()
        }
        let scheduler = ViewportScheduler(renderer: renderer, cache: RenderStore())
        let deliveries = DeliveryRecorder()

        scheduler.note([job(0), job(1)], deliver: deliveries.record)
        await fulfillment(of: [started], timeout: 1)
        scheduler.note([job(2)], deliver: deliveries.record)
        await drainMainQueue()
        gate.open()
        await scheduler.waitForIdle()

        XCTAssertEqual(renderer.startedKeys, [key(0), key(2)])
        XCTAssertEqual(renderer.event(for: key(0))?.cancelledAfter, false)
        XCTAssertEqual(deliveries.keys, [key(0), key(2)])
    }

    private func key(_ page: Int) -> RenderKey {
        .thumbnail(page: page)
    }

    private func job(_ page: Int, visible: Bool = true) -> RenderJob {
        RenderJob(request: .thumbnail(page: page, size: CGSize(width: 64, height: 64), scale: 1), priority: visible ? .screen : .thumbnail)
    }

    private func drainMainQueue() async {
        let drained = expectation(description: "main queue drained")
        DispatchQueue.main.async {
            drained.fulfill()
        }
        await fulfillment(of: [drained], timeout: 1)
    }
}

private struct RenderEvent {
    let cancelledAfter: Bool
}

private final class ControlledRenderer: PageRendering, @unchecked Sendable {
    private let lock = NSLock()
    private let handler: (RenderRequest) -> CGImage?
    private var started: [RenderKey] = []
    private var events: [RenderKey: RenderEvent] = [:]

    init(handler: @escaping (RenderRequest) -> CGImage? = { _ in makeTestImage() }) {
        self.handler = handler
    }

    var startedKeys: [RenderKey] {
        lock.lock()
        defer { lock.unlock() }
        return started
    }

    func event(for key: RenderKey) -> RenderEvent? {
        lock.lock()
        defer { lock.unlock() }
        return events[key]
    }

    func render(_ request: RenderRequest, isCancelled: @Sendable () -> Bool) -> CGImage? {
        lock.lock()
        started.append(request.key)
        lock.unlock()

        guard !isCancelled() else { return nil }
        let image = handler(request)
        let cancelledAfter = isCancelled()
        lock.lock()
        events[request.key] = RenderEvent(cancelledAfter: cancelledAfter)
        lock.unlock()
        return cancelledAfter ? nil : image
    }
}

private final class RenderGate: @unchecked Sendable {
    private let condition = NSCondition()
    private var isOpen = false

    func wait() {
        condition.lock()
        while !isOpen {
            condition.wait()
        }
        condition.unlock()
    }

    func open() {
        condition.lock()
        isOpen = true
        condition.broadcast()
        condition.unlock()
    }
}

private final class DeliveryRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [(key: RenderKey, duration: TimeInterval)] = []

    var keys: [RenderKey] {
        lock.lock()
        defer { lock.unlock() }
        return recorded.map(\.key)
    }

    func record(_ key: RenderKey, _ duration: TimeInterval) {
        lock.lock()
        recorded.append((key, duration))
        lock.unlock()
    }
}

private func makeTestImage() -> CGImage? {
    let context = CGContext(
        data: nil,
        width: 1,
        height: 1,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )
    return context?.makeImage()
}
