import Foundation

@MainActor
final class Offload {
    private var token = 0
    private var busy = false
    private var next: (() -> Void)?

    var isBusy: Bool {
        busy || next != nil
    }

    func cancel() {
        token += 1
        next = nil
    }

    func run<T: Sendable>(_ work: @escaping @Sendable () -> T, then apply: @escaping @MainActor (T) -> Void) {
        guard !busy else { return next = { [unowned self] in run(work, then: apply) } }
        busy = true
        let current = token
        Task {
            let result = await Task.detached(priority: .userInitiated, operation: work).value
            busy = false
            if current == token { apply(result) }
            if let queued = next {
                next = nil
                queued()
            }
        }
    }
}
