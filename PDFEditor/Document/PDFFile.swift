import CoreGraphics
import Foundation
import os

final class PDFFile: TileRendering, @unchecked Sendable {
    let url: URL
    let pageCount: Int
    let pageSizes: [CGSize]
    let isLocked: Bool

    private let document: CGPDFDocument
    private let queue = DispatchQueue(label: "pdfeditor.pdf")
    private let sharpBufferPool = BitmapBufferPool()
    private let previewBufferPool = BitmapBufferPool()

    init?(url: URL) {
        let signpost = OSSignposter.reader.beginInterval("DocumentOpen", id: OSSignposter.reader.makeSignpostID())
        defer { OSSignposter.reader.endInterval("DocumentOpen", signpost) }
        guard let document = CGPDFDocument(url as CFURL) else { return nil }
        self.url = url
        self.document = document
        pageCount = document.numberOfPages
        let locked = document.isEncrypted && !document.isUnlocked
        isLocked = locked
        if locked {
            pageSizes = []
            return
        }
        var sizes: [CGSize] = []
        sizes.reserveCapacity(pageCount)
        for index in 0 ..< pageCount {
            guard let page = document.page(at: index + 1) else {
                sizes.append(.zero)
                continue
            }
            sizes.append(Self.displaySize(of: page))
        }
        pageSizes = sizes
    }

    func render(_ request: TileRequest, isCancelled: @Sendable () -> Bool) -> CGImage? {
        dispatchPrecondition(condition: .notOnQueue(queue))
        guard !isCancelled() else { return nil }
        return queue.sync {
            guard !isCancelled(), let page = document.page(at: request.key.page + 1) else { return nil }
            let pool = request.key.quality == .sharp ? sharpBufferPool : previewBufferPool
            let image = Self.rasterize(page: page, request: request, pool: pool)
            guard !isCancelled() else { return nil }
            return image
        }
    }

    private static func displaySize(of page: CGPDFPage) -> CGSize {
        let box = page.getBoxRect(.cropBox)
        let turns = ((page.rotationAngle % 360) + 360) % 360
        let swapped = turns == 90 || turns == 270
        return swapped ? CGSize(width: box.height, height: box.width) : box.size
    }

    /// bitmap covers only tile
    private static func rasterize(page: CGPDFPage, request: TileRequest, pool: BitmapBufferPool) -> CGImage? {
        let scale = request.pixelsPerPoint
        let width = max(1, Int((request.rect.width * scale).rounded()))
        let height = max(1, Int((request.rect.height * scale).rounded()))
        let lease = pool.checkout(width: width, height: height, bytesPerRow: width * 4)
        guard let context = lease.makeContext() else { return nil }

        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = request.key.quality == .sharp ? .high : .low
        context.setAllowsAntialiasing(true)

        let tile = request.rect
        let pageRect = request.pageRect
        context.saveGState()
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: pageRect.minX - tile.minX, y: tile.maxY - pageRect.maxY)

        let box = CGRect(origin: .zero, size: pageRect.size)
        context.concatenate(page.getDrawingTransform(.cropBox, rect: box, rotate: 0, preserveAspectRatio: true))
        context.clip(to: page.getBoxRect(.cropBox))
        context.drawPDFPage(page)
        context.restoreGState()
        return lease.finish()
    }
}
