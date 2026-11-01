import CoreGraphics
import Foundation

enum PaperSize: String, CaseIterable, Identifiable {
    case a3
    case a4
    case a5
    case b5
    case letter
    case legal
    case tabloid
    case custom

    var id: Self {
        self
    }

    /// portrait
    var points: CGSize? {
        switch self {
        case .a3: CGSize(width: 842, height: 1191)
        case .a4: CGSize(width: 595, height: 842)
        case .a5: CGSize(width: 420, height: 595)
        case .b5: CGSize(width: 499, height: 709)
        case .letter: CGSize(width: 612, height: 792)
        case .legal: CGSize(width: 612, height: 1008)
        case .tabloid: CGSize(width: 792, height: 1224)
        case .custom: nil
        }
    }

    static var groups: [[PaperSize]] {
        let iso: [PaperSize] = [.a3, .a4, .a5, .b5], us: [PaperSize] = [.letter, .legal, .tabloid]
        return (Locale.current.measurementSystem == .us ? [us, iso] : [iso, us]) + [[.custom]]
    }
}

struct EnhanceSettings: Equatable {
    var filter = ColorFilter.none
    var flatten = false
    /// display oriented page points
    var size: CGSize?

    var isValid: Bool {
        filter != .none || flatten || size != nil
    }
}

struct EnhancedScan: @unchecked Sendable {
    let image: CGImage
    let key: OpKey
    let ctm: CGAffineTransform
    let box: CGRect?
}

enum ScanEnhance {
    static func enhance(_ data: Data, settings: EnhanceSettings) -> EnhancedScan? {
        guard settings.isValid, let content = try? PageContent(data: data), let page = PageRaster.open(data) else { return nil }
        let images = content.images.filter { !$0.isMask }
        guard let index = PageImages.best(images.map(\.frame), in: content.cropBox) else { return nil }
        let scan = images[index]
        guard let decoded = ImageCodec.render(scan.ref, reader: content.reader, mask: false)?.makeImage(),
              var bitmap = ScanBitmap(decoded, gray: _isGray(scan.ref, reader: content.reader), paper: true) else { return nil }
        if settings.flatten {
            bitmap = ScanDeskew.straighten(ScanDewarp.flatten(bitmap))
        }
        bitmap = ScanFilter.apply(settings.filter, to: bitmap) ?? bitmap
        guard let image = bitmap.image else { return nil }
        return EnhancedScan(image: image, key: scan.key, ctm: scan.ctm, box: settings.size.map { box($0, on: page) })
    }

    static func page(_ data: Data, with scan: EnhancedScan) -> Data? {
        guard var content = try? PageContent(data: data) else { return nil }
        if let box = scan.box {
            var dict = content.page
            let rect = PDFValue.array([box.minX, box.minY, box.maxX, box.maxY].map { .real($0) })
            dict["MediaBox"] = rect
            dict["CropBox"] = rect
            guard let boxed = try? PageContent(reader: content.reader, page: dict) else { return nil }
            content = boxed
        }
        var builder = PageBuilder(content)
        guard let object = ImageCodec.xobject(scan.image, into: &builder) else { return nil }
        builder.images[scan.key] = object
        return try? builder.build()
    }

    static func box(_ size: CGSize, on page: CGPDFPage) -> CGRect {
        let crop = page.getBoxRect(.cropBox)
        let content = ContentDetector.contentRect(of: page) ?? crop
        let center = CGPoint(x: content.midX, y: content.midY).applying(page.displayTransform)
        let display = CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
        return display.applying(page.displayTransform.inverted()).standardized
    }

    private static func _isGray(_ ref: PDFValue, reader: PDFFileReader) -> Bool {
        let space = reader.resolve(reader.dict(ref)["ColorSpace"])
        if let name = space.name { return ["DeviceGray", "CalGray", "G"].contains(name) }
        guard let parts = space.array, let family = reader.resolve(parts.first).name else { return false }
        if family == "CalGray" { return true }
        return family == "ICCBased" && parts.count > 1 && reader.resolve(reader.dict(parts[1])["N"]).int == 1
    }
}
