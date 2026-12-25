import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum ImageCodec {
    static let quality = 0.7
    private static let limit = 6000

    private struct _Tones {
        static let gray = _Tones(light: [1], dark: [0], range: [0, 1], isGray: true)
        static let rgb = _Tones(light: [1, 1, 1], dark: [0, 0, 0], range: [0, 1, 0, 1, 0, 1])
        static let cmyk = _Tones(light: [0, 0, 0, 0], dark: [0, 0, 0, 1], range: [0, 1, 0, 1, 0, 1, 0, 1])

        var light: [Double]
        var dark: [Double]
        var range: [Double]
        var isGray = false
    }

    private struct _Image {
        let width: Int
        let height: Int
        let mask: Bool
        let bpc: Int
        let tones: _Tones?
        let jpeg: Bool
    }

    static func render(_ ref: PDFValue, store: PDFObjects, mask: Bool) -> CGContext? {
        let info = store.dict(ref)
        guard var width = store.resolve(info["Width"]).int, var height = store.resolve(info["Height"]).int, width > 0, height > 0
        else { return nil }
        let shrink = Double(limit) / Double(max(width, height))
        if shrink < 1 {
            width = max(1, Int(Double(width) * shrink))
            height = max(1, Int(Double(height) * shrink))
        }
        guard let context = canvas(width: width, height: height) else { return nil }
        if mask { _clear(context) }
        return _draw(ref, store: store, mask: mask, into: context)
    }

    static func canvas(width: Int, height: Int) -> CGContext? {
        CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    }

    static func canvas(_ image: CGImage) -> CGContext? {
        let context = canvas(width: image.width, height: image.height)
        context?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context
    }

    static func picture(_ image: ContentImage, in content: PageContent) -> CGImage? {
        render(image.ref, store: content.store, mask: image.isMask)?.makeImage()
    }

    static func cropped(_ image: ContentImage, in content: PageContent, to unit: CGRect, into builder: inout PageBuilder)
        -> (object: PDFValue, unit: CGRect)?
    {
        guard let full = picture(image, in: content) else { return nil }
        let size = CGSize(width: full.width, height: full.height)
        let pixels = full.pixels(of: unit)
        guard !pixels.isEmpty, let part = full.cropping(to: pixels), let context = canvas(part),
              let object = image.isMask ? mask(context, into: &builder) : xobject(context, into: &builder) else { return nil }
        keep(image.ref, in: object, store: builder.store)
        let kept = CGRect(
            x: pixels.minX / size.width,
            y: 1 - pixels.maxY / size.height,
            width: pixels.width / size.width,
            height: pixels.height / size.height
        )
        return (object, kept)
    }

    static func keep(_ original: PDFValue, in made: PDFValue, store: PDFStore) {
        guard let oc = store.dict(original)["OC"] else { return }
        store.update(made) { $0["OC"] = oc }
    }

    static func burned(_ ref: PDFValue, regions: [[CGPoint]], light: Bool, into builder: inout PageBuilder) -> PDFValue? {
        let store = builder.store
        let info = store.dict(ref)
        guard let image = _image(info, store: store) else { return nil }
        var entries = info.filter { !["Filter", "DecodeParms", "Length", "DL"].contains($0.key) }
        for key in ["SMask", "Mask"] {
            guard let part = info[key], case .stream = store.resolve(part) else { continue }
            guard let burned = burned(part, regions: regions, light: key == "SMask", into: &builder) else { return nil }
            entries[key] = burned
        }
        let pixels = regions.map { $0.map { CGPoint(x: $0.x * CGFloat(image.width), y: $0.y * CGFloat(image.height)) } }
        if let tones = image.tones, [1, 2, 4, 8, 16].contains(image.bpc), let raw = try? store.decoded(ref),
           let samples = _burn(raw, image, tones: tones, decode: store.resolve(info["Decode"]).numbers, light: light, regions: pixels)
        {
            return builder.add(.flate(samples, entries))
        }
        return _redrawn(ref, image, entries: entries, regions: pixels, light: light, into: &builder)
    }

    static func xobject(_ image: CGImage, into builder: inout PageBuilder) -> PDFValue? {
        if image.colorSpace?.model == .monochrome, image.alphaInfo == .none, let jpeg = image.data(as: .jpeg, quality: quality) {
            return builder.add(.stream(_jpeg(width: image.width, height: image.height, space: "DeviceGray"), jpeg))
        }
        return canvas(image).flatMap { xobject($0, into: &builder) }
    }

    static func xobject(_ context: CGContext, into builder: inout PageBuilder) -> PDFValue? {
        guard let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let width = context.width, height = context.height, row = context.bytesPerRow
        var rgb = [UInt8](repeating: 0, count: width * height * 3)
        var alpha = [UInt8](repeating: 0, count: width * height)
        var opaque = true
        for y in 0 ..< height {
            for x in 0 ..< width {
                let source = y * row + x * 4
                let target = y * width + x
                let a = pixels[source + 3]
                alpha[target] = a
                if a < 255 { opaque = false }
                guard a > 0 else { continue }
                for channel in 0 ..< 3 {
                    rgb[target * 3 + channel] = UInt8(min(255, Int(pixels[source + channel]) * 255 / Int(a)))
                }
            }
        }
        guard let jpeg = _jpeg(Data(rgb), width: width, height: height) else { return nil }
        var dict = _jpeg(width: width, height: height, space: "DeviceRGB")
        if !opaque {
            dict["SMask"] = builder.add(.flate(Data(alpha), [
                "Type": .name("XObject"), "Subtype": .name("Image"), "Width": .int(width), "Height": .int(height),
                "ColorSpace": .name("DeviceGray"), "BitsPerComponent": .int(8), "Interpolate": .bool(true)
            ]))
        }
        return builder.add(.stream(dict, jpeg))
    }

    static func mask(_ context: CGContext, into builder: inout PageBuilder) -> PDFValue? {
        guard let bits = _samples(context, bits: true) else { return nil }
        return builder.add(.flate(bits, [
            "Type": .name("XObject"), "Subtype": .name("Image"), "Width": .int(context.width), "Height": .int(context.height),
            "ImageMask": .bool(true), "BitsPerComponent": .int(1)
        ]))
    }

    private static func _image(_ info: [String: PDFValue], store: PDFObjects) -> _Image? {
        guard let width = store.resolve(info["Width"]).int, let height = store.resolve(info["Height"]).int, width > 0, height > 0
        else { return nil }
        let mask = store.resolve(info["ImageMask"]) == .bool(true)
        let bpc = mask ? 1 : store.resolve(info["BitsPerComponent"]).int ?? 8
        let filter = store.resolve(info["Filter"])
        let last = filter.array.flatMap(\.last).map(store.resolve)?.name ?? filter.name
        return _Image(
            width: width,
            height: height,
            mask: mask,
            bpc: bpc,
            tones: mask ? .gray : _tones(info["ColorSpace"], bpc: bpc, store: store),
            jpeg: last == "DCTDecode" || last == "DCT"
        )
    }

    private static func _tones(_ value: PDFValue?, bpc: Int, store: PDFObjects) -> _Tones? {
        let space = store.resolve(value)
        let array = space.array ?? []
        let detail = array.count > 1 ? array[1] : nil
        let family = space.name ?? store.resolve(array.first).name
        switch family {
        case "DeviceGray", "CalGray", "G": return .gray
        case "DeviceRGB", "CalRGB", "RGB": return .rgb
        case "DeviceCMYK", "CMYK": return .cmyk
        case "ICCBased":
            let info = store.dict(detail)
            guard var tones = [1: _Tones.gray, 3: .rgb, 4: .cmyk][store.resolve(info["N"]).int ?? 0] else { return nil }
            if let range = store.resolve(info["Range"]).numbers, range.count == tones.range.count { tones.range = range }
            return tones
        case "Lab":
            let range = store.resolve(store.dict(detail)["Range"]).numbers.flatMap { $0.count == 4 ? $0 : nil } ?? [-100, 100, -100, 100]
            return _Tones(light: [100, 0, 0], dark: [0, 0, 0], range: [0, 100] + range)
        case "Separation", "DeviceN":
            let count = family == "DeviceN" ? store.array(detail).count : 1
            guard count > 0 else { return nil }
            let (zeros, ones) = ([Double](repeating: 0, count: count), [Double](repeating: 1, count: count))
            return _Tones(light: zeros, dark: ones, range: zip(zeros, ones).flatMap { [$0, $1] })
        case "Indexed":
            guard array.count > 3, let base = _tones(array[1], bpc: 8, store: store), let high = store.resolve(array[2]).int, high >= 0
            else { return nil }
            let table = store.resolve(array[3]).data ?? (try? store.decoded(array[3])) ?? Data()
            let width = base.light.count
            guard table.count >= (high + 1) * width else { return nil }
            let bytes = [UInt8](table)
            func nearest(_ target: [Double]) -> Double {
                let gaps = (0 ... high).map { index in
                    (0 ..< width).reduce(0.0) { sum, k in
                        let (low, span) = (base.range[2 * k], base.range[2 * k + 1] - base.range[2 * k])
                        let value = low + Double(bytes[index * width + k]) / 255 * span
                        return sum + pow((value - target[k]) / (span == 0 ? 1 : span), 2)
                    }
                }
                return Double(gaps.indices.min { gaps[$0] < gaps[$1] } ?? 0)
            }
            return _Tones(light: [nearest(base.light)], dark: [nearest(base.dark)], range: [0, Double((1 << bpc) - 1)])
        default:
            return nil
        }
    }

    private static func _burn(_ raw: Data, _ image: _Image, tones: _Tones, decode: [Double]?, light: Bool, regions: [[CGPoint]]) -> Data? {
        let (n, bpc) = (tones.light.count, image.bpc)
        let row = (image.width * n * bpc + 7) / 8
        guard raw.count >= row * image.height else { return nil }
        let box = CGRect(bounding: regions.flatMap(\.self)).integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard !box.isNull, !box.isEmpty else { return raw }
        guard let cover = _cover(regions, in: box), let covered = cover.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let ranges = decode?.count == tones.range.count ? decode ?? [] : tones.range
        let top = Double((1 << bpc) - 1)
        let values = zip(light ? tones.light : tones.dark, stride(from: 0, to: ranges.count, by: 2)).map { target, k in
            let (low, high) = (ranges[k], ranges[k + 1])
            return high == low ? 0 : Int(min(max((target - low) / (high - low) * top, 0), top).rounded())
        }
        var out = [UInt8](raw.prefix(row * image.height))
        for line in 0 ..< cover.height {
            let y = image.height - Int(box.maxY) + line
            for column in 0 ..< cover.width where covered[line * cover.bytesPerRow + column] > 0 {
                let x = Int(box.minX) + column
                for (k, value) in values.enumerated() {
                    let bit = (x * n + k) * bpc
                    let at = y * row + bit / 8
                    switch bpc {
                    case 16: (out[at], out[at + 1]) = (UInt8(value >> 8), UInt8(value & 0xFF))
                    case 8: out[at] = UInt8(value)
                    default:
                        let shift = 8 - bpc - bit % 8
                        out[at] = out[at] & ~(UInt8((1 << bpc) - 1) << shift) | UInt8(value) << shift
                    }
                }
            }
        }
        return Data(out)
    }

    private static func _cover(_ regions: [[CGPoint]], in box: CGRect) -> CGContext? {
        guard let context = CGContext(
            data: nil,
            width: Int(box.width),
            height: Int(box.height),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return nil }
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(origin: .zero, size: box.size))
        context.translateBy(x: -box.minX, y: -box.minY)
        context.setFillColor(gray: 1, alpha: 1)
        for region in regions {
            context.beginPath()
            context.addLines(between: region)
            context.closePath()
            context.fillPath()
        }
        return context
    }

    private static func _redrawn(
        _ ref: PDFValue,
        _ image: _Image,
        entries: [String: PDFValue],
        regions: [[CGPoint]],
        light: Bool,
        into builder: inout PageBuilder
    ) -> PDFValue? {
        let gray = image.mask || image.tones?.isGray == true
        let bits = gray && image.bpc == 1
        guard let context = CGContext(
            data: nil,
            width: image.width,
            height: image.height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: gray ? CGColorSpaceCreateDeviceGray() : CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: (gray ? CGImageAlphaInfo.none : .noneSkipLast).rawValue
        ) else { return nil }
        _clear(context)
        let flat = _Image(width: image.width, height: image.height, mask: image.mask, bpc: bits ? 1 : 8, tones: nil, jpeg: false)
        guard _draw(ref, store: builder.store, mask: image.mask, skip: ["SMask", "Mask"], into: context) != nil,
              let drawn = _samples(context, bits: bits),
              let samples = _burn(drawn, flat, tones: gray ? .gray : .rgb, decode: nil, light: light, regions: regions)
        else { return nil }
        var out = entries.filter { !["ColorSpace", "BitsPerComponent", "Decode", "SMaskInData"].contains($0.key) }
        if case .array = builder.store.resolve(out["Mask"]) { out["Mask"] = nil }
        out["BitsPerComponent"] = .int(bits ? 1 : 8)
        if !image.mask { out["ColorSpace"] = .name(gray ? "DeviceGray" : "DeviceRGB") }
        if image.jpeg, !bits, let jpeg = _jpeg(samples, width: image.width, height: image.height, gray: gray) {
            out["Filter"] = .name("DCTDecode")
            return builder.add(.stream(out, jpeg))
        }
        return builder.add(.flate(samples, out))
    }

    private static func _clear(_ context: CGContext) {
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
    }

    private static func _draw(_ ref: PDFValue, store: PDFObjects, mask: Bool, skip: Set<String> = [], into context: CGContext) -> CGContext? {
        let (width, height) = (context.width, context.height)
        let data = PDFStore.page(
            CGRect(x: 0, y: 0, width: width, height: height),
            content: Data("\(mask ? "0 g " : "")\(width) 0 0 \(height) 0 0 cm /Im Do".utf8)
        ) { ["XObject": .dict(["Im": $0.copy(ref, from: store, skip: skip)])] }
        guard let pdf = CGPDFDocument.open(data)?.page(at: 1) else { return nil }
        context.interpolationQuality = .none
        context.drawPDFPage(pdf)
        return context
    }

    private static func _samples(_ context: CGContext, bits: Bool) -> Data? {
        guard let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let (width, height, row, step) = (context.width, context.height, context.bytesPerRow, context.bitsPerPixel / 8)
        let channels = bits ? 1 : min(context.colorSpace?.numberOfComponents ?? 3, 3)
        let stride = bits ? (width + 7) / 8 : width * channels
        var out = [UInt8](repeating: 0, count: stride * height)
        for y in 0 ..< height {
            for x in 0 ..< width {
                let source = y * row + x * step
                if bits {
                    if pixels[source] >= 128 { out[y * stride + x / 8] |= 0x80 >> UInt8(x % 8) }
                } else {
                    for channel in 0 ..< channels {
                        out[y * stride + x * channels + channel] = pixels[source + channel]
                    }
                }
            }
        }
        return Data(out)
    }

    private static func _jpeg(width: Int, height: Int, space: String) -> [String: PDFValue] {
        [
            "Type": .name("XObject"), "Subtype": .name("Image"), "Width": .int(width), "Height": .int(height),
            "ColorSpace": .name(space), "BitsPerComponent": .int(8), "Filter": .name("DCTDecode")
        ]
    }

    private static func _jpeg(_ samples: Data, width: Int, height: Int, gray: Bool = false) -> Data? {
        guard let provider = CGDataProvider(data: samples as CFData),
              let image = CGImage(
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bitsPerPixel: gray ? 8 : 24,
                  bytesPerRow: width * (gray ? 1 : 3),
                  space: gray ? CGColorSpaceCreateDeviceGray() : CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                  provider: provider,
                  decode: nil,
                  shouldInterpolate: true,
                  intent: .defaultIntent
              )
        else { return nil }
        return image.data(as: .jpeg, quality: quality)
    }
}
