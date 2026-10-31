import CoreGraphics
@testable import PDFEditor
import XCTest

final class ViewportSchedulerTests: XCTestCase {
    func testVisibleWorkPrecedesPrefetch() async {
        let renderer = ControlledTileRenderer()
        let scheduler = ViewportScheduler(renderer: renderer, cache: TileCache())
        let visible = request(column: 0)
        let prefetch = request(column: 1)

        scheduler.note(visible: [visible], prefetch: [prefetch]) { _ in }
        await scheduler.waitForIdle()

        XCTAssertEqual(
            renderer.startedKeys,
            [visible.with(quality: .preview).key, visible.key, prefetch.with(quality: .preview).key]
        )
    }

    func testDuplicateKeysAreSubmittedOnce() async {
        let renderer = ControlledTileRenderer()
        let scheduler = ViewportScheduler(renderer: renderer, cache: TileCache())
        let visible = request(column: 0)

        scheduler.note(visible: [visible, visible], prefetch: [visible, visible]) { _ in }
        await scheduler.waitForIdle()

        XCTAssertEqual(renderer.startedKeys, [visible.with(quality: .preview).key, visible.key])
    }

    func testReplacingViewportCancelsStalePendingOperations() async {
        let oldVisible = request(column: 0)
        let staleVisible = request(column: 1)
        let newVisible = request(column: 2)
        let oldPreview = oldVisible.with(quality: .preview).key
        let started = expectation(description: "old preview started")
        let gate = RenderGate()
        let renderer = ControlledTileRenderer { request in
            if request.key == oldPreview {
                started.fulfill()
                gate.wait()
            }
            return makeTestImage()
        }
        let scheduler = ViewportScheduler(renderer: renderer, cache: TileCache())
        let redraws = RedrawRecorder()

        scheduler.note(visible: [oldVisible, staleVisible], prefetch: [], redraw: redraws.record)
        await fulfillment(of: [started], timeout: 1)
        scheduler.note(visible: [newVisible], prefetch: [], redraw: redraws.record)
        await drainMainQueue()
        gate.open()
        await scheduler.waitForIdle()

        XCTAssertEqual(
            renderer.startedKeys,
            [oldPreview, newVisible.with(quality: .preview).key, newVisible.key]
        )
        XCTAssertEqual(renderer.event(for: oldPreview)?.cancelledAfter, true)
        XCTAssertEqual(redraws.rects, [newVisible.rect, newVisible.rect])
    }

    func testFailedTileIsRetriedWithUnchangedViewport() async {
        let renderer = ControlledTileRenderer { _ in nil }
        let scheduler = ViewportScheduler(renderer: renderer, cache: TileCache())
        let visible = request(column: 0)
        let preview = visible.with(quality: .preview).key

        scheduler.note(visible: [visible], prefetch: []) { _ in }
        await scheduler.waitForIdle()
        scheduler.note(visible: [visible], prefetch: []) { _ in }
        await scheduler.waitForIdle()

        XCTAssertEqual(renderer.startedKeys, [preview, visible.key, preview, visible.key])
    }

    func testEvictedTileIsRetriedWithUnchangedViewport() async {
        let renderer = ControlledTileRenderer()
        let scheduler = ViewportScheduler(renderer: renderer, cache: TileCache(budgetBytes: 1))
        let visible = request(column: 0)
        let preview = visible.with(quality: .preview).key

        scheduler.note(visible: [visible], prefetch: []) { _ in }
        await scheduler.waitForIdle()
        scheduler.note(visible: [visible], prefetch: []) { _ in }
        await scheduler.waitForIdle()

        XCTAssertEqual(renderer.startedKeys, [preview, visible.key, preview])
    }

    func testCancelAllSuppressesLaterCallbacks() async {
        let visible = request(column: 0)
        let preview = visible.with(quality: .preview).key
        let started = expectation(description: "preview started")
        let gate = RenderGate()
        let renderer = ControlledTileRenderer { request in
            if request.key == preview {
                started.fulfill()
                gate.wait()
            }
            return makeTestImage()
        }
        let cache = TileCache()
        let scheduler = ViewportScheduler(renderer: renderer, cache: cache)
        let redraws = RedrawRecorder()

        scheduler.note(visible: [visible], prefetch: [], redraw: redraws.record)
        await fulfillment(of: [started], timeout: 1)
        scheduler.cancelAll()
        gate.open()
        await scheduler.waitForIdle()

        XCTAssertTrue(redraws.rects.isEmpty)
        XCTAssertNil(cache.image(forExact: preview))
        XCTAssertNil(cache.image(forExact: visible.key))
    }

    func testReplacementAtDeliveryBoundarySuppressesStaleDelivery() async {
        let oldVisible = request(column: 0)
        let newVisible = request(column: 1)
        let oldPreview = oldVisible.with(quality: .preview).key
        let reachedDelivery = expectation(description: "old preview reached delivery")
        let gate = RenderGate()
        let renderer = ControlledTileRenderer()
        let cache = TileCache()
        let scheduler = ViewportScheduler(renderer: renderer, cache: cache)
        let redraws = RedrawRecorder()
        scheduler.beforeDelivery = { request in
            if request.key == oldPreview {
                reachedDelivery.fulfill()
                gate.wait()
            }
        }

        scheduler.note(visible: [oldVisible], prefetch: [], redraw: redraws.record)
        await fulfillment(of: [reachedDelivery], timeout: 1)
        scheduler.note(visible: [newVisible], prefetch: [], redraw: redraws.record)
        gate.open()
        await scheduler.waitForIdle()

        XCTAssertFalse(redraws.rects.contains(oldVisible.rect))
        XCTAssertNil(cache.image(forExact: oldPreview))
        XCTAssertEqual(redraws.rects, [newVisible.rect, newVisible.rect])
    }

    func testCancelAllAtDeliveryBoundarySuppressesStaleDelivery() async {
        let visible = request(column: 0)
        let preview = visible.with(quality: .preview).key
        let reachedDelivery = expectation(description: "preview reached delivery")
        let gate = RenderGate()
        let renderer = ControlledTileRenderer()
        let cache = TileCache()
        let scheduler = ViewportScheduler(renderer: renderer, cache: cache)
        let redraws = RedrawRecorder()
        scheduler.beforeDelivery = { request in
            if request.key == preview {
                reachedDelivery.fulfill()
                gate.wait()
            }
        }

        scheduler.note(visible: [visible], prefetch: [], redraw: redraws.record)
        await fulfillment(of: [reachedDelivery], timeout: 1)
        scheduler.cancelAll()
        gate.open()
        await scheduler.waitForIdle()

        XCTAssertTrue(redraws.rects.isEmpty)
        XCTAssertNil(cache.image(forExact: preview))
    }

    @MainActor
    func testRapidViewportNotesCoalesceToLatestBeforeSubmission() async {
        let first = request(column: 0)
        let second = request(column: 1)
        let latest = request(column: 2)
        let gate = RenderGate()
        let renderer = ControlledTileRenderer { _ in
            gate.wait()
            return makeTestImage()
        }
        let scheduler = ViewportScheduler(renderer: renderer, cache: TileCache())

        scheduler.note(visible: [first], prefetch: []) { _ in }
        scheduler.note(visible: [second], prefetch: []) { _ in }
        scheduler.note(visible: [latest], prefetch: []) { _ in }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async {
                continuation.resume()
            }
        }
        gate.open()
        await scheduler.waitForIdle()

        XCTAssertEqual(renderer.startedKeys, [latest.with(quality: .preview).key, latest.key])
    }

    func testAdoptedPrefetchAndNewVisibleWorkOvertakeLowerPriorityPrefetch() async throws {
        let blocker = request(column: 0)
        let adopted = request(column: 1)
        let lowerPriority = request(column: 2)
        let blockerPreview = blocker.with(quality: .preview).key
        let adoptedPreview = adopted.with(quality: .preview).key
        let lowerPriorityPreview = lowerPriority.with(quality: .preview).key
        let started = expectation(description: "blocker started")
        let gate = RenderGate()
        let renderer = ControlledTileRenderer { request in
            if request.key == blockerPreview {
                started.fulfill()
                gate.wait()
            }
            return makeTestImage()
        }
        let scheduler = ViewportScheduler(renderer: renderer, cache: TileCache())

        scheduler.note(visible: [blocker], prefetch: [lowerPriority, adopted]) { _ in }
        await fulfillment(of: [started], timeout: 1)
        scheduler.note(visible: [adopted], prefetch: [lowerPriority]) { _ in }
        await drainMainQueue()
        gate.open()
        await scheduler.waitForIdle()

        let keys = renderer.startedKeys
        XCTAssertEqual(
            Set(keys),
            Set([blockerPreview, adoptedPreview, adopted.key, lowerPriorityPreview])
        )
        XCTAssertEqual(keys.count, 4)
        let lowerPriorityIndex = try XCTUnwrap(keys.firstIndex(of: lowerPriorityPreview))
        XCTAssertLessThan(try XCTUnwrap(keys.firstIndex(of: adoptedPreview)), lowerPriorityIndex)
        XCTAssertLessThan(try XCTUnwrap(keys.firstIndex(of: adopted.key)), lowerPriorityIndex)
    }

    func testAdditionalFallbackSuppressesOnlyCoveredPreviewWork() async {
        let renderer = ControlledTileRenderer()
        let scheduler = ViewportScheduler(renderer: renderer, cache: TileCache())
        let covered = request(column: 0)
        let cold = request(column: 1)

        scheduler.note(visible: [covered, cold], prefetch: [], additionalFallbacks: [covered.key]) { _ in }
        await scheduler.waitForIdle()

        XCTAssertEqual(
            renderer.startedKeys,
            [covered.key, cold.with(quality: .preview).key, cold.key]
        )
    }

    func testAdditionalFallbackDoesNotWeakenFailedSharpRetry() async {
        let renderer = ControlledTileRenderer { _ in nil }
        let scheduler = ViewportScheduler(renderer: renderer, cache: TileCache())
        let visible = request(column: 0)

        scheduler.note(visible: [visible], prefetch: [], additionalFallbacks: [visible.key]) { _ in }
        await scheduler.waitForIdle()
        scheduler.note(visible: [visible], prefetch: [], additionalFallbacks: [visible.key]) { _ in }
        await scheduler.waitForIdle()

        XCTAssertEqual(renderer.startedKeys, [visible.key, visible.key])
    }

    private func request(column: Int) -> TileRequest {
        TileRequest(
            key: TileKey(page: 0, zoomMillis: 1_000, scaleTag: 100, column: column, row: 0, quality: .sharp),
            rect: CGRect(x: CGFloat(column * 256), y: 0, width: 256, height: 256),
            pageRect: CGRect(x: 0, y: 0, width: 1_024, height: 256),
            pixelsPerPoint: 1
        )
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

private final class ControlledTileRenderer: TileRendering, @unchecked Sendable {
    private let lock = NSLock()
    private let handler: (TileRequest) -> CGImage?
    private var started: [TileKey] = []
    private var events: [TileKey: RenderEvent] = [:]

    init(handler: @escaping (TileRequest) -> CGImage? = { _ in makeTestImage() }) {
        self.handler = handler
    }

    var startedKeys: [TileKey] {
        lock.lock()
        defer { lock.unlock() }
        return started
    }

    func event(for key: TileKey) -> RenderEvent? {
        lock.lock()
        defer { lock.unlock() }
        return events[key]
    }

    func render(_ request: TileRequest, isCancelled: @Sendable () -> Bool) -> CGImage? {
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

private final class RedrawRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [CGRect] = []

    var rects: [CGRect] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    func record(_ rect: CGRect) {
        lock.lock()
        recorded.append(rect)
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
