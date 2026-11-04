import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

extension CGImage {
    func data(as type: UTType, quality: CGFloat? = nil, lzw: Bool = false) -> Data? {
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil) else { return nil }
        var options: [CFString: Any] = [:]
        if let quality { options[kCGImageDestinationLossyCompressionQuality] = quality }
        if lzw { options[kCGImagePropertyTIFFDictionary] = [kCGImagePropertyTIFFCompression: 5] }
        CGImageDestinationAddImage(destination, self, options as CFDictionary)
        return CGImageDestinationFinalize(destination) ? out as Data : nil
    }

    func pixels(of unit: CGRect) -> CGRect {
        let size = CGSize(width: width, height: height)
        return CGRect(
            x: unit.minX * size.width,
            y: (1 - unit.maxY) * size.height,
            width: unit.width * size.width,
            height: unit.height * size.height
        )
        .insetBy(dx: 0.01, dy: 0.01).integral.intersection(CGRect(origin: .zero, size: size))
    }

    static func decoded(_ data: Data) -> CGImage? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
    }

    @MainActor
    func save(page index: Int) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        let file = NSApp.keyWindow?.representedURL?.deletingPathExtension().lastPathComponent
        panel.nameFieldStringValue = String(localized: "Image from \(file ?? String(localized: "Untitled")), page \(index + 1)")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? data(as: .png)?.write(to: url)
    }
}

extension NSImage {
    var cgImage: CGImage? {
        cgImage(forProposedRect: nil, context: nil, hints: nil)
    }
}
