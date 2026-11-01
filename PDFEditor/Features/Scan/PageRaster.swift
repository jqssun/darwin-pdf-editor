import CoreGraphics
import Foundation

enum PageRaster {
    static let maxPixels: CGFloat = 50_000_000

    static func open(_ data: Data, page index: Int = 0) -> CGPDFPage? {
        CGDataProvider(data: data as CFData).flatMap(CGPDFDocument.init)?.page(at: index + 1)
    }

    static func render(_ page: CGPDFPage, dpi: CGFloat, gray: Bool = true) -> CGImage? {
        let size = page.displaySize
        let scale = min(dpi / 72, (maxPixels / max(size.width * size.height, 1)).squareRoot())
        let width = max(1, Int((size.width * scale).rounded()))
        let height = max(1, Int((size.height * scale).rounded()))
        let space = gray ? CGColorSpaceCreateDeviceGray() : CGColorSpace(name: CGColorSpace.sRGB)!
        let alpha = gray ? CGImageAlphaInfo.none : .noneSkipLast
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: space,
            bitmapInfo: alpha.rawValue
        )
        else { return nil }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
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
        let data = NSMutableData()
        var box = media ?? page.getBoxRect(.mediaBox)
        let crop = media ?? page.getBoxRect(.cropBox)
        guard let consumer = CGDataConsumer(data: data),
              let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
        context.beginPDFPage([kCGPDFContextMediaBox: _boxData(box), kCGPDFContextCropBox: _boxData(crop)] as CFDictionary)
        if original {
            context.saveGState()
            context.drawPDFPage(page)
            context.restoreGState()
        }
        draw(context)
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }

    private static func _boxData(_ rect: CGRect) -> CFData {
        var rect = rect
        return Data(bytes: &rect, count: MemoryLayout<CGRect>.size) as CFData
    }
}

struct PageImage {
    let frame: CGRect
    let dpi: CGFloat
}

enum PageImages {
    static func dominant(on page: CGPDFPage) -> PageImage? {
        let images = all(on: page)
        return best(images.map(\.frame), in: page.getBoxRect(.cropBox)).map { images[$0] }
    }

    /// index of frame best matches crop box
    static func best(_ frames: [CGRect], in crop: CGRect) -> Int? {
        guard let best = frames.indices.max(by: { _overlap(frames[$0], crop) < _overlap(frames[$1], crop) }) else { return nil }
        return _overlap(frames[best], crop) >= (frames.count == 1 ? 0.5 : 0.8) ? best : nil
    }

    static func all(on page: CGPDFPage) -> [PageImage] {
        guard let table = CGPDFOperatorTableCreate() else { return [] }
        defer { CGPDFOperatorTableRelease(table) }
        let scan = _Scan(table: table)
        CGPDFOperatorTableSetCallback(table, "q") { _, info in _Scan.from(info).stack.append(_Scan.from(info).ctm) }
        CGPDFOperatorTableSetCallback(table, "Q") { _, info in
            let scan = _Scan.from(info)
            scan.ctm = scan.stack.popLast() ?? scan.ctm
        }
        CGPDFOperatorTableSetCallback(table, "cm") { scanner, info in
            var values = [CGPDFReal](repeating: 0, count: 6)
            for index in (0 ..< 6).reversed() {
                guard CGPDFScannerPopNumber(scanner, &values[index]) else { return }
            }
            let scan = _Scan.from(info)
            scan.ctm = CGAffineTransform(a: values[0], b: values[1], c: values[2], d: values[3], tx: values[4], ty: values[5])
                .concatenating(scan.ctm)
        }
        CGPDFOperatorTableSetCallback(table, "Do") { scanner, info in
            var name: UnsafePointer<CChar>?
            guard CGPDFScannerPopName(scanner, &name), let name else { return }
            _Scan.from(info).draw(name, in: CGPDFScannerGetContentStream(scanner))
        }
        scan.run(CGPDFContentStreamCreateWithPage(page))
        return scan.images
    }

    private static func _overlap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let shared = a.intersection(b)
        guard !shared.isNull else { return 0 }
        let union = a.width * a.height + b.width * b.height - shared.width * shared.height
        return union > 0 ? shared.width * shared.height / union : 0
    }

    private final class _Scan {
        let table: CGPDFOperatorTableRef
        var ctm = CGAffineTransform.identity
        var stack: [CGAffineTransform] = []
        var images: [PageImage] = []
        var depth = 0

        init(table: CGPDFOperatorTableRef) {
            self.table = table
        }

        static func from(_ info: UnsafeMutableRawPointer?) -> _Scan {
            Unmanaged<_Scan>.fromOpaque(info!).takeUnretainedValue()
        }

        func run(_ content: CGPDFContentStreamRef) {
            let scanner = CGPDFScannerCreate(content, table, Unmanaged.passUnretained(self).toOpaque())
            CGPDFScannerScan(scanner)
            CGPDFScannerRelease(scanner)
            CGPDFContentStreamRelease(content)
        }

        func draw(_ name: UnsafePointer<CChar>, in content: CGPDFContentStreamRef) {
            var stream: CGPDFStreamRef?
            guard let object = CGPDFContentStreamGetResource(content, "XObject", name),
                  CGPDFObjectGetValue(object, .stream, &stream), let stream, let dict = CGPDFStreamGetDictionary(stream) else { return }
            var subtype: UnsafePointer<CChar>?
            guard CGPDFDictionaryGetName(dict, "Subtype", &subtype), let subtype else { return }
            switch String(cString: subtype) {
            case "Image":
                var width: CGPDFInteger = 0, height: CGPDFInteger = 0
                guard CGPDFDictionaryGetInteger(dict, "Width", &width), CGPDFDictionaryGetInteger(dict, "Height", &height) else { return }
                let across = hypot(ctm.a, ctm.b), down = hypot(ctm.c, ctm.d)
                guard across > 0, down > 0 else { return }
                let dpi = max(CGFloat(width) / across, CGFloat(height) / down) * 72
                images.append(PageImage(frame: CGRect(x: 0, y: 0, width: 1, height: 1).applying(ctm), dpi: dpi))
            case "Form" where depth < 4:
                var resources: CGPDFDictionaryRef?
                CGPDFDictionaryGetDictionary(dict, "Resources", &resources)
                let saved = ctm
                ctm = _matrix(dict).concatenating(ctm)
                depth += 1
                run(CGPDFContentStreamCreateWithStream(stream, resources ?? dict, content))
                depth -= 1
                ctm = saved
            default:
                break
            }
        }

        private func _matrix(_ dict: CGPDFDictionaryRef) -> CGAffineTransform {
            var array: CGPDFArrayRef?
            guard CGPDFDictionaryGetArray(dict, "Matrix", &array), let array, CGPDFArrayGetCount(array) == 6 else { return .identity }
            var values = [CGPDFReal](repeating: 0, count: 6)
            for index in 0 ..< 6 {
                CGPDFArrayGetNumber(array, index, &values[index])
            }
            return CGAffineTransform(a: values[0], b: values[1], c: values[2], d: values[3], tx: values[4], ty: values[5])
        }
    }
}
