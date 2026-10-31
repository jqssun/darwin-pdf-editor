import CoreGraphics
import Foundation

final class RenderCache: @unchecked Sendable {
    private final class Entry {
        let key: RenderKey
        let image: CGImage
        let cost: Int
        weak var previous: Entry?
        var next: Entry?

        init(key: RenderKey, image: CGImage, cost: Int) {
            self.key = key
            self.image = image
            self.cost = cost
        }
    }

    private let budgetBytes: Int
    private let lock = NSLock()
    private var store: [RenderKey: Entry] = [:]
    private var leastRecent: Entry?
    private var mostRecent: Entry?
    private var bytes = 0

    init(budgetBytes: Int = 256 * 1024 * 1024) {
        self.budgetBytes = budgetBytes
    }

    func image(for key: RenderKey) -> CGImage? {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = store[key] else { return nil }
        _touch(entry)
        return entry.image
    }

    func insert(_ image: CGImage, for key: RenderKey) {
        lock.lock()
        defer { lock.unlock() }
        guard store[key] == nil else { return }
        let entry = Entry(key: key, image: image, cost: image.width * image.height * 4)
        store[key] = entry
        _appendMostRecent(entry)
        bytes += entry.cost
        while bytes > budgetBytes, store.count > 1, let oldest = leastRecent {
            _remove(oldest)
        }
    }

    func removeAll(where shouldRemove: (RenderKey) -> Bool) {
        lock.lock()
        defer { lock.unlock() }
        var entry = leastRecent
        while let current = entry {
            entry = current.next
            if shouldRemove(current.key) {
                _remove(current)
            }
        }
    }

    private func _touch(_ entry: Entry) {
        guard mostRecent !== entry else { return }
        _detach(entry)
        _appendMostRecent(entry)
    }

    private func _appendMostRecent(_ entry: Entry) {
        entry.previous = mostRecent
        entry.next = nil
        if let mostRecent {
            mostRecent.next = entry
        } else {
            leastRecent = entry
        }
        mostRecent = entry
    }

    private func _remove(_ entry: Entry) {
        _detach(entry)
        store.removeValue(forKey: entry.key)
        bytes -= entry.cost
    }

    private func _detach(_ entry: Entry) {
        entry.previous?.next = entry.next
        entry.next?.previous = entry.previous
        if leastRecent === entry {
            leastRecent = entry.next
        }
        if mostRecent === entry {
            mostRecent = entry.previous
        }
        entry.previous = nil
        entry.next = nil
    }
}

final class RenderStore: Sendable {
    let thumbnails: RenderCache
    let details: RenderCache

    init(thumbnailBytes: Int = 512 * 1024 * 1024, detailBytes: Int = 256 * 1024 * 1024) {
        thumbnails = RenderCache(budgetBytes: thumbnailBytes)
        details = RenderCache(budgetBytes: detailBytes)
    }

    func image(for key: RenderKey) -> CGImage? {
        _cache(for: key).image(for: key)
    }

    func insert(_ image: CGImage, for key: RenderKey) {
        _cache(for: key).insert(image, for: key)
    }

    private func _cache(for key: RenderKey) -> RenderCache {
        if case .thumbnail = key { thumbnails } else { details }
    }
}
