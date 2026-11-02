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
    }

    let picture: Picture?
    let box: CGRect?
}

enum ScanEnhance {
    static func enhance(_ data: Data, settings: EnhanceSettings) -> EnhancedScan? {
        guard settings.isValid, let content = try? PageContent(data: data), let page = PageRaster.open(data) else { return nil }
        let picture = content.scan(masks: false).flatMap { _picture($0, in: content, settings: settings) }
        let box = settings.size.map { box($0, on: page) }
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
        return EnhancedScan.Picture(image: image, key: scan.key, ctm: scan.ctm)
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
        try builder.build()
    }

    static func box(_ size: CGSize, on page: CGPDFPage) -> CGRect {
        let display = page.displaySize
        let origin = CGPoint(x: (display.width - size.width) / 2, y: (display.height - size.height) / 2)
        return CGRect(origin: origin, size: size).applying(page.displayTransform.inverted()).standardized
    }
}
