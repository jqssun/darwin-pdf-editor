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

    private let lock = NSLock()
    private var budget: Int
    private var store: [RenderKey: Entry] = [:]
    private var leastRecent: Entry?
    private var mostRecent: Entry?
    private var bytes = 0

    init(budget: Int) {
        self.budget = budget
    }

    func limit(to bytes: Int) {
        lock.lock()
        defer { lock.unlock() }
        budget = bytes
        _trim()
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
        _trim()
    }

    func keeping(_ moves: [Int: RenderMove]) -> RenderCache {
        lock.lock()
        defer { lock.unlock() }
        let kept = RenderCache(budget: budget)
        var entry = leastRecent
        while let current = entry {
            if let moved = moves[current.key.page]?.apply(current.image, current.key) { kept.insert(moved.image, for: moved.key) }
            entry = current.next
        }
        return kept
    }

    func covering(
        _ rect: CGRect,
        page: Int,
        zoomMillis: Int,
        scaleTag: Int,
        scale: CGFloat
    ) -> (image: CGImage, key: RenderKey, rect: CGRect)? {
        lock.lock()
        defer { lock.unlock() }
        for (key, entry) in store {
            guard case let .detail(index, keyZoom, keyScale, pixels) = key, index == page, keyZoom == zoomMillis, keyScale == scaleTag,
                  pixels.covers(rect, at: scale) else { continue }
            _touch(entry)
            return (entry.image, key, pixels.rect(at: scale))
        }
        return nil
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

    private func _trim() {
        while bytes > budget, store.count > 1, let oldest = leastRecent {
            _remove(oldest)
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

    convenience init(thumbnailBytes: Int = 32 << 20, detailBytes: Int = 64 << 20) {
        self.init(thumbnails: RenderCache(budget: thumbnailBytes), details: RenderCache(budget: detailBytes))
    }

    private init(thumbnails: RenderCache, details: RenderCache) {
        self.thumbnails = thumbnails
        self.details = details
    }

    func keeping(_ moves: [Int: RenderMove]) -> RenderStore {
        RenderStore(thumbnails: thumbnails.keeping(moves), details: details.keeping(moves))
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
