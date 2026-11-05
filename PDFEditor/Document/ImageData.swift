import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#endif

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
        #if os(macOS)
        let file = NSApp.keyWindow?.representedURL?.deletingPathExtension().lastPathComponent
        let actions = ExportActions(editor: nil, name: "", window: nil)
        #else
        let file = ReaderController.main?.model.fileName
        let actions = ExportActions(editor: nil, name: "")
        #endif
        let name = String(localized: "Image from \(file ?? String(localized: "Untitled")), page \(index + 1)")
        Task { await actions._save(name, types: [.png]) { try? self.data(as: .png)?.write(to: $0) } }
    }
}
