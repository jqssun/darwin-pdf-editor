import CoreGraphics
import Foundation

final class PDFCanvas {
    private let data = NSMutableData()
    private let context: CGContext
    private(set) var pages = 0

    init?() {
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: nil, nil) else { return nil }
        self.context = context
    }

    static func page(_ media: CGRect, crop: CGRect? = nil, draw: (CGContext) -> Void) -> Data? {
        guard let canvas = PDFCanvas() else { return nil }
        canvas.page(media, crop: crop, draw: draw)
        return canvas.finish()
    }

    func page(_ media: CGRect, crop: CGRect? = nil, draw: (CGContext) -> Void) {
        var boxes = [kCGPDFContextMediaBox: Self._data(media)]
        if let crop { boxes[kCGPDFContextCropBox] = Self._data(crop) }
        context.beginPDFPage(boxes as CFDictionary)
        draw(context)
        context.endPDFPage()
        pages += 1
    }

    func finish() -> Data {
        context.closePDF()
        return data as Data
    }

    private static func _data(_ rect: CGRect) -> CFData {
        var rect = rect
        return Data(bytes: &rect, count: MemoryLayout<CGRect>.size) as CFData
    }
}

extension CGPDFDocument {
    static func open(_ data: Data) -> CGPDFDocument? {
        CGDataProvider(data: data as CFData).flatMap(CGPDFDocument.init)
    }

    static func open(_ data: Data, password: String) -> CGPDFDocument? {
        CGDataProvider(data: data as CFData).flatMap { open($0, password: password) }
    }

    static func open(_ provider: CGDataProvider, password: String) -> CGPDFDocument? {
        let document = CGPDFDocument(provider)
        if let document, document.isEncrypted, !document.isUnlocked { _ = document.unlockWithPassword(password) }
        return document
    }
}

extension CGContext {
    func fill(_ outer: CGRect, outside inner: CGRect, color: CGColor) {
        saveGState()
        setFillColor(color)
        addRect(outer)
        addRect(inner)
        fillPath(using: .evenOdd)
        restoreGState()
    }

    static func render(width: Int, height: Int, space: CGColorSpace?, alpha: Bool = false) -> CGContext? {
        CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: space ?? CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: (alpha ? CGImageAlphaInfo.premultipliedFirst : .noneSkipFirst).rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        )
    }

    static func paper(width: Int, height: Int, gray: Bool = false) -> CGContext? {
        let space = gray ? CGColorSpaceCreateDeviceGray() : CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let alpha = gray ? CGImageAlphaInfo.none : .noneSkipLast
        let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: space,
            bitmapInfo: alpha.rawValue
        )
        context?.setFillColor(gray: 1, alpha: 1)
        context?.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context
    }
}
