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

    func testThumbnailWorkSurvivesViewportReplacement() async {
        let started = expectation(description: "blocker started")
        let gate = RenderGate()
        let renderer = ControlledRenderer { request in
            if request.key == .thumbnail(page: 0) {
                started.fulfill()
                gate.wait()
            }
            return makeTestImage()
        }
        let scheduler = ViewportScheduler(renderer: renderer, cache: RenderStore())

        scheduler.note([job(0), job(1, visible: false)]) { _, _ in }
        await fulfillment(of: [started], timeout: 1)
        scheduler.note([job(2)]) { _, _ in }
        await drainMainQueue()
        gate.open()
        await scheduler.waitForIdle()

        XCTAssertEqual(renderer.startedKeys, [key(0), key(2), key(1)])
    }

    func testDeliveryReportsRenderDuration() async {
        let renderer = ControlledRenderer { _ in
            Thread.sleep(forTimeInterval: 0.02)
            return makeTestImage()
        }
        let scheduler = ViewportScheduler(renderer: renderer, cache: RenderStore())
        let deliveries = DeliveryRecorder()

        scheduler.note([job(0)], deliver: deliveries.record)
        await scheduler.waitForIdle()

        XCTAssertGreaterThanOrEqual(deliveries.durations.first ?? 0, 0.015)
    }

    func testFailedRenderIsRetriedWithUnchangedViewport() async {
        let renderer = ControlledRenderer { _ in nil }
        let scheduler = ViewportScheduler(renderer: renderer, cache: RenderStore())

        scheduler.note([job(0)]) { _, _ in }
        await scheduler.waitForIdle()
        scheduler.note([job(0)]) { _, _ in }
        await scheduler.waitForIdle()

        XCTAssertEqual(renderer.startedKeys, [key(0), key(0)])
    }

    func testEvictedRenderIsRetriedWithUnchangedViewport() async {
        let renderer = ControlledRenderer()
        let scheduler = ViewportScheduler(renderer: renderer, cache: RenderStore(thumbnailBytes: 1, detailBytes: 1))

        scheduler.note([job(0), job(1)]) { _, _ in }
        await scheduler.waitForIdle()
        scheduler.note([job(0), job(1)]) { _, _ in }
        await scheduler.waitForIdle()

        XCTAssertEqual(renderer.startedKeys, [key(0), key(1), key(0)])
    }

    func testCancelAllSuppressesLaterCallbacks() async {
        let started = expectation(description: "job started")
        let gate = RenderGate()
        let renderer = ControlledRenderer { _ in
            started.fulfill()
            gate.wait()
            return makeTestImage()
        }
        let cache = RenderStore()
        let scheduler = ViewportScheduler(renderer: renderer, cache: cache)
        let deliveries = DeliveryRecorder()

        scheduler.note([job(0)], deliver: deliveries.record)
        await fulfillment(of: [started], timeout: 1)
        scheduler.cancelAll()
        gate.open()
        await scheduler.waitForIdle()

        XCTAssertTrue(deliveries.keys.isEmpty)
        XCTAssertNil(cache.image(for: key(0)))
    }

    func testReplacementLetsInFlightRenderDeliver() async {
        let reachedDelivery = expectation(description: "old job reached delivery")
        let gate = RenderGate()
        let cache = RenderStore()
        let scheduler = ViewportScheduler(renderer: ControlledRenderer(), cache: cache)
        let deliveries = DeliveryRecorder()
        scheduler.beforeDelivery = { request in
            if request.key == .thumbnail(page: 0) {
                reachedDelivery.fulfill()
                gate.wait()
            }
        }

        scheduler.note([job(0)], deliver: deliveries.record)
        await fulfillment(of: [reachedDelivery], timeout: 1)
        scheduler.note([job(1)], deliver: deliveries.record)
        gate.open()
        await scheduler.waitForIdle()

        XCTAssertNotNil(cache.image(for: key(0)))
        XCTAssertEqual(deliveries.keys, [key(0), key(1)])
    }

    func testCancelAllAtDeliveryBoundarySuppressesStaleDelivery() async {
        let reachedDelivery = expectation(description: "job reached delivery")
        let gate = RenderGate()
        let cache = RenderStore()
        let scheduler = ViewportScheduler(renderer: ControlledRenderer(), cache: cache)
        let deliveries = DeliveryRecorder()
        scheduler.beforeDelivery = { _ in
            reachedDelivery.fulfill()
            gate.wait()
        }

        scheduler.note([job(0)], deliver: deliveries.record)
        await fulfillment(of: [reachedDelivery], timeout: 1)
        scheduler.cancelAll()
        gate.open()
        await scheduler.waitForIdle()

        XCTAssertTrue(deliveries.keys.isEmpty)
        XCTAssertNil(cache.image(for: key(0)))
    }

    @MainActor
    func testRapidViewportNotesCoalesceToLatestBeforeSubmission() async {
        let gate = RenderGate()
        let renderer = ControlledRenderer { _ in
            gate.wait()
            return makeTestImage()
        }
        let scheduler = ViewportScheduler(renderer: renderer, cache: RenderStore())

        scheduler.note([job(0)]) { _, _ in }
        scheduler.note([job(1)]) { _, _ in }
        scheduler.note([job(2)]) { _, _ in }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async {
                continuation.resume()
            }
        }
        gate.open()
        await scheduler.waitForIdle()

        XCTAssertEqual(renderer.startedKeys, [key(2)])
    }

    func testAdoptedPrefetchAndNewVisibleWorkOvertakeLowerPriorityPrefetch() async throws {
        let started = expectation(description: "blocker started")
        let gate = RenderGate()
        let renderer = ControlledRenderer { request in
            if request.key == .thumbnail(page: 0) {
                started.fulfill()
                gate.wait()
            }
            return makeTestImage()
        }
        let scheduler = ViewportScheduler(renderer: renderer, cache: RenderStore())

        scheduler.note([job(0), job(2, visible: false), job(1, visible: false)]) { _, _ in }
        await fulfillment(of: [started], timeout: 1)
        scheduler.note([job(1), job(3), job(2, visible: false)]) { _, _ in }
        await drainMainQueue()
        gate.open()
        await scheduler.waitForIdle()

        let keys = renderer.startedKeys
        XCTAssertEqual(Set(keys), Set([key(0), key(1), key(2), key(3)]))
        XCTAssertEqual(keys.count, 4)
        let lowerPriority = try XCTUnwrap(keys.firstIndex(of: key(2)))
        XCTAssertLessThan(try XCTUnwrap(keys.firstIndex(of: key(1))), lowerPriority)
        XCTAssertLessThan(try XCTUnwrap(keys.firstIndex(of: key(3))), lowerPriority)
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

    var durations: [TimeInterval] {
        lock.lock()
        defer { lock.unlock() }
        return recorded.map(\.duration)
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
