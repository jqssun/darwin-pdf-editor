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

final class DeliveryToken: @unchecked Sendable {
    var target: (@MainActor (RenderKey, TimeInterval) -> Void)?

    func deliver(_ key: RenderKey, duration: TimeInterval) {
        DispatchQueue.main.async { [self] in
            MainActor.assumeIsolated {
                target?(key, duration)
            }
        }
    }
}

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
        queue.maxConcurrentOperationCount = renderer.lanes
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
                guard !isCancelled(), let image = image?.prepared() else { return }
                state.deliver(request, image: image, duration: duration, operation: operation, cache: cache)
            }
            operation.completionBlock = { [weak operation, state] in
                guard let operation else { return }
                state.complete(request.key, operation: operation)
            }
            queue.addOperation(operation)
        }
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
        !operation.isExecuting
    }
}

private final class SchedulerState: @unchecked Sendable {
    private let lock = NSRecursiveLock()
    private var generation = 0
    private var latest: ViewportSnapshot?
    private var submissionScheduled = false
    private var pending: [RenderKey: PendingRender] = [:]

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
            lock.unlock()
            return nil
        }
        self.latest = nil
        lock.unlock()
        return latest
    }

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
        return true
    }

    func deliver(_ request: RenderRequest, image: CGImage, duration: TimeInterval, operation: BlockOperation, cache: RenderStore) {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = pending[request.key], entry.operation === operation else { return }
        pending.removeValue(forKey: request.key)
        guard !operation.isCancelled else { return }
        cache.insert(image, for: request.key)
        entry.deliver(request.key, duration)
    }

    func complete(_ key: RenderKey, operation: BlockOperation) {
        lock.lock()
        if pending[key]?.operation === operation {
            pending.removeValue(forKey: key)
        }
        lock.unlock()
    }

    func cancelAll() -> [BlockOperation] {
        lock.lock()
        generation += 1
        latest = nil
        let operations = pending.values.map(\.operation)
        pending.removeAll()
        lock.unlock()
        return operations
    }
}
