import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum ImageCodec {
    static let quality = 0.7
    private static let limit = 6000

    static func render(_ ref: PDFValue, reader: PDFFileReader, mask: Bool) -> CGContext? {
        let info = reader.dict(ref)
        guard var width = reader.resolve(info["Width"]).int, var height = reader.resolve(info["Height"]).int, width > 0, height > 0
        else { return nil }
        let shrink = Double(limit) / Double(max(width, height))
        if shrink < 1 {
            width = max(1, Int(Double(width) * shrink))
            height = max(1, Int(Double(height) * shrink))
        }
        var writer = PDFFileWriter()
        let image = writer.copy(ref, from: reader)
        let content = Data("\(mask ? "0 g " : "")\(width) 0 0 \(height) 0 0 cm /Im Do".utf8)
        let stream = writer.add(.stream([:], content))
        let pages = writer.add(.null)
        let page = writer.add(.dict([
            "Type": .name("Page"), "Parent": pages, "MediaBox": .array([.int(0), .int(0), .int(width), .int(height)]),
            "Resources": .dict(["XObject": .dict(["Im": image])]), "Contents": stream
        ]))
        writer.set(pages, to: .dict(["Type": .name("Pages"), "Kids": .array([page]), "Count": .int(1)]))
        let root = writer.add(.dict(["Type": .name("Catalog"), "Pages": pages]))
        guard let provider = CGDataProvider(data: writer.data(root: root) as CFData), let pdf = CGPDFDocument(provider)?.page(at: 1),
              let context = canvas(width: width, height: height)
        else { return nil }
        if mask {
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        context.interpolationQuality = .none
        context.drawPDFPage(pdf)
        return context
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

    static func xobject(_ image: CGImage, into builder: inout PageBuilder) -> PDFValue? {
        guard let context = canvas(width: image.width, height: image.height) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return xobject(context, into: &builder)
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
                guard a > 0 else { continue }
                if a < 255 { opaque = false }
                for channel in 0 ..< 3 {
                    rgb[target * 3 + channel] = UInt8(min(255, Int(pixels[source + channel]) * 255 / Int(a)))
                }
            }
        }
        guard let jpeg = _jpeg(Data(rgb), width: width, height: height) else { return nil }
        var dict: [String: PDFValue] = [
            "Type": .name("XObject"), "Subtype": .name("Image"), "Width": .int(width), "Height": .int(height),
            "ColorSpace": .name("DeviceRGB"), "BitsPerComponent": .int(8), "Filter": .name("DCTDecode")
        ]
        if !opaque {
            dict["SMask"] = builder.add(.stream([
                "Type": .name("XObject"), "Subtype": .name("Image"), "Width": .int(width), "Height": .int(height),
                "ColorSpace": .name("DeviceGray"), "BitsPerComponent": .int(8), "Interpolate": .bool(true), "Filter": .name("FlateDecode")
            ], PDFFileReader.deflate(Data(alpha))))
        }
        return builder.add(.stream(dict, jpeg))
    }

    static func mask(_ context: CGContext, into builder: inout PageBuilder) -> PDFValue? {
        guard let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let width = context.width, height = context.height, row = context.bytesPerRow
        let stride = (width + 7) / 8
        var bits = [UInt8](repeating: 0, count: stride * height)
        for y in 0 ..< height {
            for x in 0 ..< width where pixels[y * row + x * 4] >= 128 {
                bits[y * stride + x / 8] |= 0x80 >> UInt8(x % 8)
            }
        }
        return builder.add(.stream([
            "Type": .name("XObject"), "Subtype": .name("Image"), "Width": .int(width), "Height": .int(height),
            "ImageMask": .bool(true), "BitsPerComponent": .int(1), "Filter": .name("FlateDecode")
        ], PDFFileReader.deflate(Data(bits))))
    }

    private static func _jpeg(_ rgb: Data, width: Int, height: Int) -> Data? {
        guard let provider = CGDataProvider(data: rgb as CFData),
              let image = CGImage(
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bitsPerPixel: 24,
                  bytesPerRow: width * 3,
                  space: CGColorSpaceCreateDeviceRGB(),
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
