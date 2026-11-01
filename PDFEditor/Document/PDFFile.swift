import CoreGraphics
import Foundation
import os

final class PDFFile: PageRendering, @unchecked Sendable {
    let pageCount: Int
    let pageSizes: [CGSize]
    let isLocked: Bool

    private let data: Data
    private let password: String
    private var document: CGPDFDocument
    private let queue = DispatchQueue(label: "pdfeditor.pdf")
    private let thumbnailPool = BitmapBufferPool()
    private let detailPool = BitmapBufferPool()

    init?(data: Data, password: String = "") {
        let signpost = OSSignposter.reader.beginInterval("DocumentOpen", id: OSSignposter.reader.makeSignpostID())
        defer { OSSignposter.reader.endInterval("DocumentOpen", signpost) }
        guard let document = Self._open(data, password: password) else { return nil }
        self.data = data
        self.password = password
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
            sizes.append(page.displaySize)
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
            if let fresh = Self._open(data, password: password) {
                document = fresh
            }
        }
    }

    private static func _open(_ data: Data, password: String) -> CGPDFDocument? {
        let document = CGDataProvider(data: data as CFData).flatMap(CGPDFDocument.init)
        if let document, document.isEncrypted, !document.isUnlocked {
            _ = document.unlockWithPassword(password)
        }
        return document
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

        let box = page.displaySize
        context.saveGState()
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -request.rect.minX, y: request.rect.maxY - request.pageSize.height)
        context.scaleBy(x: request.pageSize.width / box.width, y: request.pageSize.height / box.height)
        context.concatenate(page.displayTransform)
        context.clip(to: page.getBoxRect(.cropBox))
        context.drawPDFPage(page)
        context.restoreGState()
        return lease.finish()
    }
}

extension CGPDFPage {
    var displaySize: CGSize {
        let box = getBoxRect(.cropBox)
        let turns = ((rotationAngle % 360) + 360) % 360
        return turns == 90 || turns == 270 ? CGSize(width: box.height, height: box.width) : box.size
    }

    /// page space to display space
    var displayTransform: CGAffineTransform {
        getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: displaySize), rotate: 0, preserveAspectRatio: true)
    }
}
