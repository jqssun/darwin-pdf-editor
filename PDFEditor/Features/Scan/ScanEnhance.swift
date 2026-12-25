import CoreGraphics
import Foundation

struct EnhanceSettings: Equatable {
    var filter = ColorFilter.none
    var flatten = false
    var size: CGSize?

    var isValid: Bool {
        filter != .none || flatten || size != nil
    }
}

struct EnhancedScan: @unchecked Sendable {
    struct Picture {
        let image: CGImage
        let key: OpKey
        let ctm: CGAffineTransform
        let flattened: Bool
    }

    let picture: Picture?
    let box: CGRect?
}

enum ScanEnhance {
    static func enhance(_ data: Data, settings: EnhanceSettings) -> EnhancedScan? {
        guard settings.isValid, let content = try? PageContent(data: data), let page = PageRaster.open(data) else { return nil }
        let picture = content.scan(masks: false).flatMap { _picture($0, in: content, settings: settings) }
        let box = settings.size.map { Self.box($0, on: page) }
        guard picture != nil || box != nil else { return nil }
        return EnhancedScan(picture: picture, box: box)
    }

    private static func _picture(_ scan: ContentImage, in content: PageContent, settings: EnhanceSettings) -> EnhancedScan.Picture? {
        guard let decoded = ImageCodec.picture(scan, in: content),
              var bitmap = ScanBitmap(decoded, gray: content.components(content.store.dict(scan.ref)["ColorSpace"]) == 1, paper: true)
        else { return nil }
        if settings.flatten {
            bitmap = ScanDeskew.straighten(ScanDewarp.flatten(bitmap))
        }
        let filtered = ScanFilter.apply(settings.filter, to: bitmap)
        guard settings.flatten || filtered != nil, let image = (filtered ?? bitmap).image else { return nil }
        return EnhancedScan.Picture(image: image, key: scan.key, ctm: scan.ctm, flattened: settings.flatten)
    }

    static func apply(_ scan: EnhancedScan, to page: Page) throws {
        if let box = scan.box {
            page.setBox("MediaBox", to: box)
            page.setBox("CropBox", to: box)
        }
        guard let picture = scan.picture else { return }
        var builder = try PageBuilder(PageContent(page: page))
        guard let object = ImageCodec.xobject(picture.image, into: &builder) else { throw ScanError.content }
        if let original = builder.content.images.first(where: { $0.key == picture.key }) {
            ImageCodec.keep(original.ref, in: object, store: builder.store)
        }
        builder.images[picture.key] = object
        if picture.flattened { builder.removeTextLayer() }
        try builder.build()
    }

    static func box(_ size: CGSize, on page: CGPDFPage) -> CGRect {
        let display = page.displaySize
        let origin = CGPoint(x: (display.width - size.width) / 2, y: (display.height - size.height) / 2)
        return CGRect(origin: origin, size: size).applying(page.displayTransform.inverted()).standardized
    }
}
