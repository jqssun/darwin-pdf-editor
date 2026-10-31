import CoreGraphics
import Foundation
import os

enum RenderPriority {
    case screen
    case thumbnail
}

struct RenderJob {
    let request: RenderRequest
    let priority: RenderPriority
}

typealias RenderDelivery = @Sendable (RenderKey, TimeInterval) -> Void

/// serial
final class ViewportScheduler: @unchecked Sendable {
    private let renderer: any PageRendering
    private let cache: RenderStore
    private let queue: OperationQueue
    private let state = SchedulerState()

    init(renderer: any PageRendering, cache: RenderStore) {
        self.renderer = renderer
        self.cache = cache
        queue = OperationQueue()
        queue.name = "pdfeditor.render"
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
    }

    func note(_ jobs: [RenderJob], deliver: @escaping RenderDelivery) {
        guard state.replace(jobs: jobs, deliver: deliver) else { return }
        DispatchQueue.main.async {
            self.submitLatest()
        }
    }

    func cancelAll() {
        cancel(state.cancelAll())
        queue.cancelAllOperations()
    }

    #if DEBUG
        var beforeDelivery: (@Sendable (RenderRequest) -> Void)? {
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

        var submitted: Set<RenderKey> = []
        for job in snapshot.jobs {
            let request = job.request
            guard submitted.insert(request.key).inserted,
                  cache.image(for: request.key) == nil,
                  !state.contains(request.key) else { continue }

            let operation = BlockOperation()
            operation.queuePriority = job.priority == .screen ? .high : .low
            guard state.register(request.key, operation: operation, priority: job.priority, snapshot: snapshot) else { continue }
            operation.addExecutionBlock { [weak operation, renderer, cache, state, request] in
                guard let operation else { return }
                let isCancelled: @Sendable () -> Bool = { [weak operation] in
                    operation?.isCancelled ?? true
                }
                guard !isCancelled() else { return }
                let start = CFAbsoluteTimeGetCurrent()
                let image = OSSignposter.reader.withIntervalSignpost("PageRender") {
                    renderer.render(request, isCancelled: isCancelled)
                }
                let duration = CFAbsoluteTimeGetCurrent() - start
                guard !isCancelled(), let image else { return }
                #if DEBUG
                    state.beforeDelivery?(request)
                #endif
                state.deliver(request, image: image, duration: duration, operation: operation, cache: cache)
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

private struct ViewportSnapshot {
    let generation: Int
    let jobs: [RenderJob]
    let deliver: RenderDelivery
}

private final class PendingRender {
    let operation: BlockOperation
    var priority: RenderPriority
    var deliver: RenderDelivery

    init(operation: BlockOperation, priority: RenderPriority, snapshot: ViewportSnapshot) {
        self.operation = operation
        self.priority = priority
        deliver = snapshot.deliver
    }

    var isDroppable: Bool {
        priority == .screen && !operation.isExecuting
    }
}

private final class SchedulerState: @unchecked Sendable {
    private let lock = NSRecursiveLock()
    private var generation = 0
    private var latest: ViewportSnapshot?
    private var submissionScheduled = false
    private var isSubmitting = false
    private var pending: [RenderKey: PendingRender] = [:]
    private var unfinishedOperations = 0
    private var idleWaiters: [CheckedContinuation<Void, Never>] = []

    #if DEBUG
        var beforeDelivery: (@Sendable (RenderRequest) -> Void)?
    #endif

    func replace(jobs: [RenderJob], deliver: @escaping RenderDelivery) -> Bool {
        lock.lock()
        generation += 1
        latest = ViewportSnapshot(generation: generation, jobs: jobs, deliver: deliver)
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
        var priorities: [RenderKey: RenderPriority] = [:]
        for job in snapshot.jobs where priorities[job.request.key] != .screen {
            priorities[job.request.key] = job.priority
        }
        lock.lock()
        guard generation == snapshot.generation else {
            lock.unlock()
            return []
        }
        var stale: [BlockOperation] = []
        for (key, entry) in pending {
            if entry.operation.isCancelled || entry.operation.isFinished || (priorities[key] == nil && entry.isDroppable) {
                pending.removeValue(forKey: key)
                stale.append(entry.operation)
                continue
            }
            entry.deliver = snapshot.deliver
            if let priority = priorities[key], priority != entry.priority {
                entry.priority = priority
                entry.operation.queuePriority = priority == .screen ? .high : .low
            }
        }
        lock.unlock()
        return stale
    }

    func contains(_ key: RenderKey) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return pending[key] != nil
    }

    func register(_ key: RenderKey, operation: BlockOperation, priority: RenderPriority, snapshot: ViewportSnapshot) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard generation == snapshot.generation, pending[key] == nil else { return false }
        pending[key] = PendingRender(operation: operation, priority: priority, snapshot: snapshot)
        unfinishedOperations += 1
        return true
    }

    /// atomic with viewport replacement
    func deliver(_ request: RenderRequest, image: CGImage, duration: TimeInterval, operation: BlockOperation, cache: RenderStore) {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = pending[request.key], entry.operation === operation else { return }
        pending.removeValue(forKey: request.key)
        guard !operation.isCancelled else { return }
        cache.insert(image, for: request.key)
        entry.deliver(request.key, duration)
    }

    func endSubmission() {
        lock.lock()
        isSubmitting = false
        let waiters = takeIdleWaitersIfNeeded()
        lock.unlock()
        resume(waiters)
    }

    func complete(_ key: RenderKey, operation: BlockOperation) {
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
