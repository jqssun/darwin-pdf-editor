import CoreGraphics
import Foundation
import os

enum RenderPlan {
    static func prefetch(from around: [TileRequest], excluding visible: [TileRequest]) -> [TileRequest] {
        let visibleKeys = Set(visible.map(\.key))
        return around.filter { !visibleKeys.contains($0.key) }
    }

    static func jobs(
        visible: [TileRequest],
        prefetch: [TileRequest],
        hasFallback: (TileKey) -> Bool
    ) -> [TileRequest] {
        var jobs: [TileRequest] = []
        jobs.reserveCapacity(visible.count * 2 + prefetch.count)
        for request in visible {
            if !hasFallback(request.key) {
                jobs.append(request.with(quality: .preview))
            }
            jobs.append(request.with(quality: .sharp))
        }
        for request in prefetch {
            jobs.append(request.with(quality: .preview))
        }
        return jobs
    }
}

/// serial
final class ViewportScheduler: @unchecked Sendable {
    private let renderer: any TileRendering
    private let cache: TileCache
    private let queue: OperationQueue
    private let state = SchedulerState()

    init(renderer: any TileRendering, cache: TileCache) {
        self.renderer = renderer
        self.cache = cache
        queue = OperationQueue()
        queue.name = "pdfeditor.render"
        queue.maxConcurrentOperationCount = 1
    }

    func note(
        visible: [TileRequest],
        prefetch: [TileRequest],
        additionalFallbacks: Set<TileKey> = [],
        redraw: @escaping @Sendable (CGRect) -> Void
    ) {
        let extra = RenderPlan.prefetch(from: prefetch, excluding: visible)
        var fallbackKeys = additionalFallbacks
        for request in visible where cache.image(forExact: request.key) == nil {
            if cache.image(for: request.key) != nil {
                fallbackKeys.insert(request.key)
            }
        }
        let requests = RenderPlan.jobs(visible: visible, prefetch: extra) { fallbackKeys.contains($0) }
        let visibleJobCount = visible.reduce(0) { count, request in
            count + (fallbackKeys.contains(request.key) ? 1 : 2)
        }
        let jobs = requests.enumerated().map { index, request in
            RenderJob(request: request, isVisible: index < visibleJobCount)
        }
        guard state.replace(jobs: jobs, redraw: redraw) else { return }
        DispatchQueue.main.async {
            self.submitLatest()
        }
    }

    func cancelAll() {
        cancel(state.cancelAll())
        queue.cancelAllOperations()
    }

    #if DEBUG
        var beforeDelivery: (@Sendable (TileRequest) -> Void)? {
            get { state.beforeDelivery }
            set { state.beforeDelivery = newValue }
        }

        func waitForIdle() async {
            await withCheckedContinuation { continuation in
                state.waitForIdle(continuation)
            }
        }
    #endif

    private func submitLatest() {
        guard let snapshot = state.beginSubmission() else { return }
        cancel(state.prepare(snapshot))

        var submitted: Set<TileKey> = []
        for job in snapshot.jobs {
            let request = job.request
            guard submitted.insert(request.key).inserted,
                  cache.image(forExact: request.key) == nil,
                  !state.contains(request.key) else { continue }

            let operation = BlockOperation()
            operation.queuePriority = job.isVisible ? .high : .normal
            guard state.register(request.key, operation: operation, snapshot: snapshot) else { continue }
            operation.addExecutionBlock { [weak operation, renderer, cache, state, request] in
                guard let operation else { return }
                let isCancelled: @Sendable () -> Bool = { [weak operation] in
                    operation?.isCancelled ?? true
                }
                guard !isCancelled() else { return }
                let image = OSSignposter.reader.withIntervalSignpost("TileRender") {
                    renderer.render(request, isCancelled: isCancelled)
                }
                guard !isCancelled(), let image else { return }
                #if DEBUG
                    state.beforeDelivery?(request)
                #endif
                state.deliver(request, image: image, operation: operation, cache: cache)
            }
            operation.completionBlock = { [weak operation, state] in
                guard let operation else { return }
                state.complete(request.key, operation: operation)
            }
            queue.addOperation(operation)
        }
        state.endSubmission()
    }

    private func cancel(_ operations: [BlockOperation]) {
        for operation in operations where !operation.isCancelled && !operation.isFinished {
            operation.cancel()
        }
    }
}

private struct RenderJob {
    let request: TileRequest
    let isVisible: Bool
}

private struct ViewportSnapshot {
    let generation: Int
    let jobs: [RenderJob]
    let redraw: @Sendable (CGRect) -> Void
}

private final class PendingRender {
    let operation: BlockOperation
    var generation: Int
    var redraw: @Sendable (CGRect) -> Void

    init(operation: BlockOperation, snapshot: ViewportSnapshot) {
        self.operation = operation
        generation = snapshot.generation
        redraw = snapshot.redraw
    }
}

private final class SchedulerState: @unchecked Sendable {
    private let lock = NSRecursiveLock()
    private var generation = 0
    private var latest: ViewportSnapshot?
    private var submissionScheduled = false
    private var isSubmitting = false
    private var pending: [TileKey: PendingRender] = [:]
    private var unfinishedOperations = 0
    private var idleWaiters: [CheckedContinuation<Void, Never>] = []

    #if DEBUG
        var beforeDelivery: (@Sendable (TileRequest) -> Void)?
    #endif

    func replace(jobs: [RenderJob], redraw: @escaping @Sendable (CGRect) -> Void) -> Bool {
        lock.lock()
        generation += 1
        latest = ViewportSnapshot(generation: generation, jobs: jobs, redraw: redraw)
        if submissionScheduled {
            lock.unlock()
            return false
        }
        submissionScheduled = true
        lock.unlock()
        return true
    }

    func beginSubmission() -> ViewportSnapshot? {
        lock.lock()
        submissionScheduled = false
        guard let latest else {
            let waiters = takeIdleWaitersIfNeeded()
            lock.unlock()
            resume(waiters)
            return nil
        }
        self.latest = nil
        isSubmitting = true
        lock.unlock()
        return latest
    }

    /// returns stale operations to cancel
    func prepare(_ snapshot: ViewportSnapshot) -> [BlockOperation] {
        let desiredKeys = Set(snapshot.jobs.map { $0.request.key })
        var priorities: [TileKey: Bool] = [:]
        for job in snapshot.jobs {
            priorities[job.request.key] = job.isVisible
        }
        lock.lock()
        guard generation == snapshot.generation else {
            lock.unlock()
            return []
        }
        var stale: [BlockOperation] = []
        for (key, entry) in pending {
            guard desiredKeys.contains(key), !entry.operation.isCancelled, !entry.operation.isFinished else {
                pending.removeValue(forKey: key)
                stale.append(entry.operation)
                continue
            }
            entry.generation = snapshot.generation
            entry.redraw = snapshot.redraw
            entry.operation.queuePriority = priorities[key] == true ? .high : .normal
        }
        lock.unlock()
        return stale
    }

    func contains(_ key: TileKey) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return pending[key] != nil
    }

    func register(_ key: TileKey, operation: BlockOperation, snapshot: ViewportSnapshot) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard generation == snapshot.generation, pending[key] == nil else { return false }
        pending[key] = PendingRender(operation: operation, snapshot: snapshot)
        unfinishedOperations += 1
        return true
    }

    /// atomic with viewport replacement
    func deliver(_ request: TileRequest, image: CGImage, operation: BlockOperation, cache: TileCache) {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = pending[request.key], entry.operation === operation else { return }
        pending.removeValue(forKey: request.key)
        guard entry.generation == generation, !operation.isCancelled else { return }
        cache.insert(image, for: request.key)
        entry.redraw(request.rect)
    }

    func endSubmission() {
        lock.lock()
        isSubmitting = false
        let waiters = takeIdleWaitersIfNeeded()
        lock.unlock()
        resume(waiters)
    }

    func complete(_ key: TileKey, operation: BlockOperation) {
        lock.lock()
        if pending[key]?.operation === operation {
            pending.removeValue(forKey: key)
        }
        unfinishedOperations -= 1
        let waiters = takeIdleWaitersIfNeeded()
        lock.unlock()
        resume(waiters)
    }

    func cancelAll() -> [BlockOperation] {
        lock.lock()
        generation += 1
        latest = nil
        let operations = pending.values.map(\.operation)
        pending.removeAll()
        let waiters = takeIdleWaitersIfNeeded()
        lock.unlock()
        resume(waiters)
        return operations
    }

    func waitForIdle(_ continuation: CheckedContinuation<Void, Never>) {
        lock.lock()
        guard !isIdle else {
            lock.unlock()
            continuation.resume()
            return
        }
        idleWaiters.append(continuation)
        lock.unlock()
    }

    private var isIdle: Bool {
        !submissionScheduled && !isSubmitting && unfinishedOperations == 0
    }

    private func takeIdleWaitersIfNeeded() -> [CheckedContinuation<Void, Never>] {
        guard isIdle, !idleWaiters.isEmpty else { return [] }
        let waiters = idleWaiters
        idleWaiters.removeAll()
        return waiters
    }

    private func resume(_ waiters: [CheckedContinuation<Void, Never>]) {
        for waiter in waiters {
            waiter.resume()
        }
    }
}
