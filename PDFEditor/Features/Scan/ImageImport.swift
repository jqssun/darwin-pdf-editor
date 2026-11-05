import ImageIO
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#endif

enum ImagePDF {
    static func make(_ sources: [CGImageSource]) -> Data? {
        guard let canvas = PDFCanvas() else { return nil }
        for source in sources {
            guard let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { continue }
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
            let dpiX = (properties[kCGImagePropertyDPIWidth] as? CGFloat).flatMap { $0 > 0 ? $0 : nil } ?? 72
            let dpiY = (properties[kCGImagePropertyDPIHeight] as? CGFloat).flatMap { $0 > 0 ? $0 : nil } ?? 72
            let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
            let size = CGSize(width: CGFloat(image.width) * 72 / dpiX, height: CGFloat(image.height) * 72 / dpiY)
            canvas.page(CGRect(origin: .zero, size: orientation >= 5 ? CGSize(width: size.height, height: size.width) : size)) { context in
                context.concatenate(_orient(orientation, size))
                context.draw(image, in: CGRect(origin: .zero, size: size))
            }
        }
        return canvas.pages > 0 ? canvas.finish() : nil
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

    #if os(macOS)
    @MainActor
    static var clipboard: Data? {
        make(from: .general)
    }

    static func make(from pasteboard: NSPasteboard) -> Data? {
        make(pdf: pasteboard.data(forType: .pdf)) {
            pasteboard.readObjects(
                forClasses: [NSURL.self],
                options: [.urlReadingContentsConformToTypes: [UTType.image.identifier]]
            ) as? [URL] ?? []
        } images: {
            let types = NSImage.imageTypes.map { NSPasteboard.PasteboardType($0) }
            return (pasteboard.pasteboardItems ?? []).compactMap { item in item.availableType(from: types).flatMap(item.data(forType:)) }
        }
    }
    #else
    @MainActor
    static var clipboard: Data? {
        let board = Clipboard.general
        return make(pdf: board.data(UTType.pdf.identifier)) {
            board.imageFiles
        } images: {
            board.imageData
        }
    }
    #endif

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

#if os(macOS)
@MainActor
final class ContinuityCamera: NSObject {
    static let shared = ContinuityCamera()

    var open: ((Data) -> Void)?
    private var installed = false
    private let requestors = NSMapTable<NSWindow, _Requestor>.weakToStrongObjects()

    func install(open: @escaping (Data) -> Void) {
        self.open = open
        guard !installed else { return }
        installed = true
        NSApp.registerServicesMenuSendTypes([], returnTypes: [.pdf] + NSImage.imageTypes.map { NSPasteboard.PasteboardType($0) })
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(_windowBecameKey),
            name: NSWindow.didBecomeKeyNotification,
            object: nil
        )
    }

    func attach(to window: NSWindow) {
        let requestor = requestors.object(forKey: window) ?? _Requestor()
        requestors.setObject(requestor, forKey: window)
        var last: NSResponder? = window.contentView
        while let responder = last, responder !== requestor, responder.nextResponder !== window {
            last = responder.nextResponder
        }
        guard let last, last !== requestor else { return }
        requestor.nextResponder = window
        last.nextResponder = requestor
    }

    func read(_ pasteboard: NSPasteboard) -> Bool {
        guard let data = ImagePDF.make(from: pasteboard), let open else { return false }
        open(data)
        return true
    }

    @objc private func _windowBecameKey(_ note: Notification) {
        (note.object as? NSWindow).map(attach)
    }

    private final class _Requestor: NSResponder, @preconcurrency NSServicesMenuRequestor {
        override func validRequestor(forSendType sendType: NSPasteboard.PasteboardType?, returnType: NSPasteboard.PasteboardType?) -> Any? {
            if sendType == nil, let returnType, returnType == .pdf || NSImage.imageTypes.contains(returnType.rawValue) {
                return self
            }
            return super.validRequestor(forSendType: sendType, returnType: returnType)
        }

        func readSelection(from pasteboard: NSPasteboard) -> Bool {
            ContinuityCamera.shared.read(pasteboard)
        }
    }
}
#endif
