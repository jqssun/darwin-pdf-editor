import CoreGraphics
import Foundation

final class BitmapBufferPool: @unchecked Sendable {
    fileprivate final class Storage {
        var data: UnsafeMutableRawPointer
        var capacity: Int

        init(capacity: Int) {
            guard let data = calloc(1, capacity) else {
                preconditionFailure("Unable to allocate bitmap buffer")
            }
            self.data = data
            self.capacity = capacity
            precondition(UInt(bitPattern: data) % 16 == 0)
        }

        func grow(to capacity: Int) {
            guard capacity > self.capacity else { return }
            guard let newData = realloc(data, capacity) else {
                preconditionFailure("Unable to grow bitmap buffer")
            }
            data = newData
            self.capacity = capacity
            precondition(UInt(bitPattern: newData) % 16 == 0)
        }

        deinit {
            free(data)
        }
    }

    final class Lease: @unchecked Sendable {
        let data: UnsafeMutableRawPointer
        let byteCount: Int

        private let pool: BitmapBufferPool
        private let width: Int
        private let height: Int
        private let bytesPerRow: Int
        private let stateLock = NSLock()
        private var storage: Storage?
        private var didFinish = false

        fileprivate init(
            pool: BitmapBufferPool,
            storage: Storage,
            width: Int,
            height: Int,
            bytesPerRow: Int,
            byteCount: Int
        ) {
            self.pool = pool
            self.storage = storage
            data = storage.data
            self.width = width
            self.height = height
            self.bytesPerRow = bytesPerRow
            self.byteCount = byteCount
        }

        func makeContext() -> CGContext? {
            stateLock.lock()
            let isAvailable = storage != nil && !didFinish
            stateLock.unlock()
            guard isAvailable else { return nil }
            return CGContext(
                data: data,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: Self.bitmapInfo
            )
        }

        /// provider keeps lease alive
        func finish() -> CGImage? {
            stateLock.lock()
            guard storage != nil, !didFinish else {
                stateLock.unlock()
                return nil
            }
            didFinish = true
            stateLock.unlock()

            let retainedLease = Unmanaged.passRetained(self)
            guard let provider = CGDataProvider(
                dataInfo: retainedLease.toOpaque(),
                data: data,
                size: byteCount,
                releaseData: { info, _, _ in
                    guard let info else { return }
                    let lease = Unmanaged<Lease>.fromOpaque(info).takeRetainedValue()
                    lease.recycle()
                }
            ) else {
                retainedLease.release()
                recycle()
                return nil
            }

            return CGImage(
                width: width,
                height: height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: bytesPerRow,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue: Self.bitmapInfo),
                provider: provider,
                decode: nil,
                shouldInterpolate: true,
                intent: .defaultIntent
            )
        }

        deinit {
            recycle()
        }

        private static var bitmapInfo: UInt32 {
            CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        }

        private func recycle() {
            stateLock.lock()
            let storage = storage
            self.storage = nil
            stateLock.unlock()
            if let storage {
                pool.attach(storage)
            }
        }
    }

    private let lock = NSLock()
    private var detached: [Storage] = []

    func checkout(width: Int, height: Int, bytesPerRow: Int) -> Lease {
        let (minimumBytesPerRow, widthOverflow) = width.multipliedReportingOverflow(by: 4)
        precondition(width > 0 && height > 0 && !widthOverflow && bytesPerRow >= minimumBytesPerRow)
        let (byteCount, sizeOverflow) = bytesPerRow.multipliedReportingOverflow(by: height)
        precondition(!sizeOverflow && byteCount > 0)

        lock.lock()
        let detachedStorage = bestBufferIndex(for: byteCount).map { detached.remove(at: $0) }
        lock.unlock()

        let storage = detachedStorage ?? Storage(capacity: byteCount)
        storage.grow(to: byteCount)
        memset(storage.data, 0, byteCount)
        return Lease(
            pool: self,
            storage: storage,
            width: width,
            height: height,
            bytesPerRow: bytesPerRow,
            byteCount: byteCount
        )
    }

    private func attach(_ storage: Storage) {
        lock.lock()
        detached.append(storage)
        lock.unlock()
    }

    /// smallest that fits
    private func bestBufferIndex(for byteCount: Int) -> Int? {
        var bestFit: Int?
        var bestUndersized: Int?
        for (index, storage) in detached.enumerated() {
            if storage.capacity >= byteCount {
                if bestFit == nil || storage.capacity < detached[bestFit!].capacity {
                    bestFit = index
                }
            } else if bestUndersized == nil || storage.capacity > detached[bestUndersized!].capacity {
                bestUndersized = index
            }
        }
        return bestFit ?? bestUndersized
    }
}
