import CoreGraphics
import Foundation

final class TileCache: @unchecked Sendable {
    private final class Entry {
        let key: TileKey
        let image: CGImage
        let cost: Int
        weak var previous: Entry?
        var next: Entry?

        init(key: TileKey, image: CGImage, cost: Int) {
            self.key = key
            self.image = image
            self.cost = cost
        }
    }

    private let budgetBytes: Int
    private let lock = NSLock()
    private var store: [TileKey: Entry] = [:]
    private var leastRecent: Entry?
    private var mostRecent: Entry?
    private var bytes = 0

    init(budgetBytes: Int = 96 * 1024 * 1024) {
        self.budgetBytes = budgetBytes
    }

    func image(for key: TileKey) -> CGImage? {
        lock.lock()
        defer { lock.unlock() }
        if let exact = store[key] {
            touch(exact)
            return exact.image
        }
        guard key.quality == .sharp else { return nil }
        var previewKey = key
        previewKey.quality = .preview
        guard let preview = store[previewKey] else { return nil }
        touch(preview)
        return preview.image
    }

    func image(forExact key: TileKey) -> CGImage? {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = store[key] else { return nil }
        touch(entry)
        return entry.image
    }

    func insert(_ image: CGImage, for key: TileKey) {
        let cost = image.width * image.height * 4
        lock.lock()
        defer { lock.unlock() }
        if key.quality == .sharp {
            removePreview(forSharpKey: key)
        }
        if store[key] != nil { return }
        let entry = Entry(key: key, image: image, cost: cost)
        store[key] = entry
        appendMostRecent(entry)
        bytes += cost
        while bytes > budgetBytes, store.count > 1, let oldest = leastRecent {
            remove(oldest)
        }
    }

    func removeLevels(except kept: Set<TileLevel>) {
        lock.lock()
        defer { lock.unlock() }
        var entry = leastRecent
        while let current = entry {
            entry = current.next
            if !kept.contains(current.key.level) {
                remove(current)
            }
        }
    }

    private func removePreview(forSharpKey key: TileKey) {
        var previewKey = key
        previewKey.quality = .preview
        if let preview = store[previewKey] {
            remove(preview)
        }
    }

    private func touch(_ entry: Entry) {
        guard mostRecent !== entry else { return }
        detach(entry)
        appendMostRecent(entry)
    }

    private func appendMostRecent(_ entry: Entry) {
        entry.previous = mostRecent
        entry.next = nil
        if let mostRecent {
            mostRecent.next = entry
        } else {
            leastRecent = entry
        }
        mostRecent = entry
    }

    private func remove(_ entry: Entry) {
        detach(entry)
        store.removeValue(forKey: entry.key)
        bytes -= entry.cost
    }

    private func detach(_ entry: Entry) {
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
