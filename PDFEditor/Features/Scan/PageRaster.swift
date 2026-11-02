import CoreGraphics
import Foundation

enum PageRaster {
    static let maxPixels: CGFloat = 50_000_000

    static func open(_ data: Data, page index: Int = 0) -> CGPDFPage? {
        CGPDFDocument.open(data)?.page(at: index + 1)
    }

    static func render(_ page: CGPDFPage, dpi: CGFloat, gray: Bool = true) -> CGImage? {
        let size = page.displaySize
        let scale = min(dpi / 72, (maxPixels / max(size.width * size.height, 1)).squareRoot())
        let width = max(1, Int((size.width * scale).rounded()))
        let height = max(1, Int((size.height * scale).rounded()))
        guard let context = CGContext.paper(width: width, height: height, gray: gray) else { return nil }
        context.interpolationQuality = .high
        context.scaleBy(x: CGFloat(width) / size.width, y: CGFloat(height) / size.height)
        context.concatenate(page.displayTransform)
        context.clip(to: page.getBoxRect(.cropBox))
        context.drawPDFPage(page)
        return context.makeImage()
    }
}

enum PageWriter {
    /// redraws page content
    static func page(from page: CGPDFPage, media: CGRect? = nil, original: Bool = true, draw: (CGContext) -> Void = { _ in }) -> Data? {
        PDFCanvas.page(media ?? page.getBoxRect(.mediaBox), crop: media ?? page.getBoxRect(.cropBox)) { context in
            if original {
                context.saveGState()
                context.drawPDFPage(page)
                context.restoreGState()
            }
            draw(context)
        }
    }
}

extension PageContent {
    func scan(masks: Bool = true) -> ContentImage? {
        let candidates = masks ? images : images.filter { !$0.isMask }
        guard let best = candidates.max(by: { _overlap($0.frame) < _overlap($1.frame) }) else { return nil }
        return _overlap(best.frame) >= (candidates.count == 1 ? 0.5 : 0.8) ? best : nil
    }

    private func _overlap(_ frame: CGRect) -> CGFloat {
        let shared = frame.intersection(cropBox)
        guard !shared.isNull else { return 0 }
        let union = frame.width * frame.height + cropBox.width * cropBox.height - shared.width * shared.height
        return union > 0 ? shared.width * shared.height / union : 0
    }
}
