import CoreGraphics
import Foundation
import os

final class PDFFile: PageRendering, @unchecked Sendable {
    let isLocked: Bool

    private let provider: CGDataProvider
    private let password: String
    private var document: CGPDFDocument
    private let queue = DispatchQueue(label: "pdfeditor.pdf")

    convenience init?(data: Data, password: String = "") {
        self.init(parts: [data], password: password)
    }

    init?(parts: [Data], password: String = "") {
        let signpost = OSSignposter.reader.beginInterval("DocumentOpen", id: OSSignposter.reader.makeSignpostID())
        defer { OSSignposter.reader.endInterval("DocumentOpen", signpost) }
        guard let provider = CGDataProvider.joined(parts),
              let document = CGPDFDocument.open(provider, password: password) else { return nil }
        self.provider = provider
        self.password = password
        self.document = document
        isLocked = document.isEncrypted && !document.isUnlocked
    }

    func render(_ request: RenderRequest, isCancelled: @Sendable () -> Bool) -> CGImage? {
        guard !isCancelled(), let page = queue.sync(execute: { document.page(at: request.key.page + 1) }) else { return nil }
        let image = Self._rasterize(page, request)
        return isCancelled() ? nil : image
    }

    func reopen() {
        queue.async { [self] in
            if let fresh = CGPDFDocument.open(provider, password: password) {
                document = fresh
            }
        }
    }

    private static func _rasterize(_ page: CGPDFPage, _ request: RenderRequest) -> CGImage? {
        let scale = request.pixelsPerPoint
        let width = max(1, Int((request.rect.width * scale).rounded()))
        let height = max(1, Int((request.rect.height * scale).rounded()))
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: request.space,
            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .high
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -request.rect.minX, y: request.rect.maxY - request.pageSize.height)
        let box = page.displaySize
        context.scaleBy(x: request.pageSize.width / box.width, y: request.pageSize.height / box.height)
        context.concatenate(page.displayTransform)
        context.clip(to: page.getBoxRect(.cropBox))
        context.drawPDFPage(page)
        return context.makeImage()
    }
}

private final class Segments {
    let parts: [Data]
    let count: Int

    init(_ parts: [Data]) {
        self.parts = parts
        count = parts.reduce(0) { $0 + $1.count }
    }

    func read(into buffer: UnsafeMutableRawPointer, at position: Int, count wanted: Int) -> Int {
        var start = 0, done = 0
        for part in parts {
            let offset = position + done - start
            if offset >= 0, offset < part.count, done < wanted {
                let take = min(wanted - done, part.count - offset)
                part.withUnsafeBytes { (buffer + done).copyMemory(from: $0.baseAddress! + offset, byteCount: take) }
                done += take
            }
            start += part.count
        }
        return done
    }
}

private extension CGDataProvider {
    static func joined(_ parts: [Data]) -> CGDataProvider? {
        let segments = Segments(parts)
        var callbacks = CGDataProviderDirectCallbacks(
            version: 0,
            getBytePointer: nil,
            releaseBytePointer: nil,
            getBytesAtPosition: { info, buffer, position, count in
                Unmanaged<Segments>.fromOpaque(info!).takeUnretainedValue().read(into: buffer, at: Int(position), count: count)
            },
            releaseInfo: { info in Unmanaged<Segments>.fromOpaque(info!).release() }
        )
        return CGDataProvider(directInfo: Unmanaged.passRetained(segments).toOpaque(), size: off_t(segments.count), callbacks: &callbacks)
    }
}

extension CGPDFPage {
    var displaySize: CGSize {
        let box = getBoxRect(.cropBox)
        let turns = ((rotationAngle % 360) + 360) % 360
        return turns == 90 || turns == 270 ? CGSize(width: box.height, height: box.width) : box.size
    }

    var displayTransform: CGAffineTransform {
        getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: displaySize), rotate: 0, preserveAspectRatio: true)
    }
}
