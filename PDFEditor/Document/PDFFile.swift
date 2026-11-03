import CoreGraphics
import Foundation
import os

final class PDFFile: PageRendering, @unchecked Sendable {
    let isLocked: Bool

    private let data: Data
    private let password: String
    private var document: CGPDFDocument
    private let queue = DispatchQueue(label: "pdfeditor.pdf")

    init?(data: Data, password: String = "") {
        let signpost = OSSignposter.reader.beginInterval("DocumentOpen", id: OSSignposter.reader.makeSignpostID())
        defer { OSSignposter.reader.endInterval("DocumentOpen", signpost) }
        guard let document = CGPDFDocument.open(data, password: password) else { return nil }
        self.data = data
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
            if let fresh = CGPDFDocument.open(data, password: password) {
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
