import ImageIO
import UniformTypeIdentifiers

enum ImagePDF {
    static func make(_ sources: [CGImageSource], paper: CGSize? = nil) -> Data? {
        guard let canvas = PDFCanvas() else { return nil }
        for source in sources {
            guard let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { continue }
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
            let dpiX = (properties[kCGImagePropertyDPIWidth] as? CGFloat).flatMap { $0 > 0 ? $0 : nil } ?? 72
            let dpiY = (properties[kCGImagePropertyDPIHeight] as? CGFloat).flatMap { $0 > 0 ? $0 : nil } ?? 72
            let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
            let size = CGSize(width: CGFloat(image.width) * 72 / dpiX, height: CGFloat(image.height) * 72 / dpiY)
            let shown = orientation >= 5 ? CGSize(width: size.height, height: size.width) : size
            let page = paper.map { _turned($0, like: shown) } ?? shown
            canvas.page(CGRect(origin: .zero, size: page)) { context in
                if paper != nil { context.concatenate(shown.fit(in: CGRect(origin: .zero, size: page))) }
                context.concatenate(_orient(orientation, size))
                context.draw(image, in: CGRect(origin: .zero, size: size))
            }
        }
        return canvas.pages > 0 ? canvas.finish() : nil
    }

    static func make(scans images: [CGImage], paper: CGSize?) -> Data? {
        let jpegs = images.compactMap { $0.data(as: .jpeg, quality: Exporter.jpegQuality) }
        return make(jpegs.compactMap { CGImageSourceCreateWithData($0 as CFData, nil) }, paper: paper)
    }

    static func make(urls: [URL]) -> Data? {
        make(urls.compactMap { CGImageSourceCreateWithURL($0 as CFURL, nil) })
    }

    static func make(pdf: Data?, files: () -> [URL], images: () -> [Data]) -> Data? {
        if let pdf, (try? PDFFileReader(data: pdf)) != nil {
            return pdf
        }
        let files = files()
        if !files.isEmpty {
            return make(urls: files)
        }
        return make(images().compactMap { CGImageSourceCreateWithData($0 as CFData, nil) })
    }

    @MainActor
    static var clipboard: Data? {
        make(from: .general)
    }

    @MainActor
    static func make(from board: Clipboard) -> Data? {
        make(pdf: board.data(UTType.pdf.identifier)) { board.imageFiles } images: { board.imageData }
    }

    private static func _turned(_ paper: CGSize, like size: CGSize) -> CGSize {
        (paper.width > paper.height) == (size.width > size.height) ? paper : CGSize(width: paper.height, height: paper.width)
    }

    private static func _orient(_ orientation: Int, _ size: CGSize) -> CGAffineTransform {
        let w = size.width, h = size.height
        return switch orientation {
        case 2: CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: w, ty: 0)
        case 3: CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: w, ty: h)
        case 4: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: h)
        case 5: CGAffineTransform(a: 0, b: -1, c: -1, d: 0, tx: h, ty: w)
        case 6: CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: w)
        case 7: CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0)
        case 8: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: h, ty: 0)
        default: .identity
        }
    }
}
