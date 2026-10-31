import CoreGraphics
import Foundation
import os

final class PDFFile: PageRendering, @unchecked Sendable {
    let url: URL
    let pageCount: Int
    let pageSizes: [CGSize]
    let isLocked: Bool

    private var document: CGPDFDocument
    private let queue = DispatchQueue(label: "pdfeditor.pdf")
    private let thumbnailPool = BitmapBufferPool()
    private let detailPool = BitmapBufferPool()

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

    func render(_ request: RenderRequest, isCancelled: @Sendable () -> Bool) -> CGImage? {
        dispatchPrecondition(condition: .notOnQueue(queue))
        guard !isCancelled() else { return nil }
        return queue.sync {
            guard !isCancelled(), let page = document.page(at: request.key.page + 1) else { return nil }
            let pool = if case .thumbnail = request.key { thumbnailPool } else { detailPool }
            let image = Self.rasterize(page: page, request: request, pool: pool)
            guard !isCancelled() else { return nil }
            return image
        }
    }

    func reopen() {
        queue.async { [self] in
            if let fresh = CGPDFDocument(url as CFURL) {
                document = fresh
            }
        }
    }

    private static func displaySize(of page: CGPDFPage) -> CGSize {
        let box = page.getBoxRect(.cropBox)
        let turns = ((page.rotationAngle % 360) + 360) % 360
        let swapped = turns == 90 || turns == 270
        return swapped ? CGSize(width: box.height, height: box.width) : box.size
    }

    private static func rasterize(page: CGPDFPage, request: RenderRequest, pool: BitmapBufferPool) -> CGImage? {
        let scale = request.pixelsPerPoint
        let width = max(1, Int((request.rect.width * scale).rounded()))
        let height = max(1, Int((request.rect.height * scale).rounded()))
        let lease = pool.checkout(width: width, height: height, bytesPerRow: width * 4)
        guard let context = lease.makeContext() else { return nil }

        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .high
        context.setAllowsAntialiasing(true)

        let box = displaySize(of: page)
        context.saveGState()
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -request.rect.minX, y: request.rect.maxY - request.pageSize.height)
        context.scaleBy(x: request.pageSize.width / box.width, y: request.pageSize.height / box.height)
        context.concatenate(page.getDrawingTransform(
            .cropBox,
            rect: CGRect(origin: .zero, size: box),
            rotate: 0,
            preserveAspectRatio: true
        ))
        context.clip(to: page.getBoxRect(.cropBox))
        context.drawPDFPage(page)
        context.restoreGState()
        return lease.finish()
    }
}
