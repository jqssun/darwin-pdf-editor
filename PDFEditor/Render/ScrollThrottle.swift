import CoreGraphics
import Foundation

struct ScrollThrottle {
    private var renderTimes: [Int: TimeInterval] = [:]
    private var lastRedraw: [Int: CFAbsoluteTime] = [:]
    private var lastScroll: (origin: CGPoint, time: CFAbsoluteTime)?
    private(set) var velocity: CGVector = .zero

    mutating func beginDrag(pages: [Int], at time: CFAbsoluteTime) {
        lastScroll = nil
        velocity = .zero
        for page in pages {
            lastRedraw[page] = time
        }
    }

    mutating func scrolled(to origin: CGPoint, at time: CFAbsoluteTime) {
        if let last = lastScroll, time > last.time {
            velocity = CGVector(dx: (origin.x - last.origin.x) / (time - last.time), dy: (origin.y - last.origin.y) / (time - last.time))
        }
        lastScroll = (origin, time)
    }

    mutating func rendered(page: Int, duration: TimeInterval) {
        renderTimes[page] = max(renderTimes[page] ?? 0, duration)
    }

    mutating func redrew(page: Int, at time: CFAbsoluteTime) {
        lastRedraw[page] = time
    }

    mutating func forget(page: Int) {
        renderTimes[page] = nil
        lastRedraw[page] = nil
    }

    func target(for page: Int, around region: CGRect, at time: CFAbsoluteTime) -> CGRect? {
        let budget = renderTimes[page] ?? 0
        if let last = lastRedraw[page], time - last < budget { return nil }
        return region.offsetBy(dx: velocity.dx * budget, dy: velocity.dy * budget)
    }
}
