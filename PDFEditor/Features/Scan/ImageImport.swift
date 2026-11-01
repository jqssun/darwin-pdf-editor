import AppKit
import ImageIO
import PDFKit
import UniformTypeIdentifiers

enum ImagePDF {
    /// one page per image
    static func make(_ sources: [CGImageSource]) -> Data? {
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: nil, nil) else { return nil }
        var pages = 0
        for source in sources {
            guard let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { continue }
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
            let dpiX = (properties[kCGImagePropertyDPIWidth] as? CGFloat).flatMap { $0 > 0 ? $0 : nil } ?? 72
            let dpiY = (properties[kCGImagePropertyDPIHeight] as? CGFloat).flatMap { $0 > 0 ? $0 : nil } ?? 72
            let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
            let size = CGSize(width: CGFloat(image.width) * 72 / dpiX, height: CGFloat(image.height) * 72 / dpiY)
            var box = CGRect(origin: .zero, size: orientation >= 5 ? CGSize(width: size.height, height: size.width) : size)
            context.beginPDFPage([kCGPDFContextMediaBox: Data(bytes: &box, count: MemoryLayout<CGRect>.size)] as CFDictionary)
            context.concatenate(_orient(orientation, size))
            context.draw(image, in: CGRect(origin: .zero, size: size))
            context.endPDFPage()
            pages += 1
        }
        context.closePDF()
        return pages > 0 ? data as Data : nil
    }

    static func make(urls: [URL]) -> Data? {
        make(urls.compactMap { CGImageSourceCreateWithURL($0 as CFURL, nil) })
    }

    static func make(from pasteboard: NSPasteboard) -> Data? {
        if let pdf = pasteboard.data(forType: .pdf), PDFDocument(data: pdf) != nil {
            return pdf
        }
        let files = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingContentsConformToTypes: [UTType.image.identifier]]
        ) as? [URL] ?? []
        if !files.isEmpty {
            return make(urls: files)
        }
        let types = NSImage.imageTypes.map { NSPasteboard.PasteboardType($0) }
        let images = (pasteboard.pasteboardItems ?? []).compactMap { item in
            item.availableType(from: types).flatMap(item.data(forType:)).flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }
        }
        return make(images)
    }

    static func canMake(from pasteboard: NSPasteboard) -> Bool {
        pasteboard.availableType(from: [.pdf] + NSImage.imageTypes.map { NSPasteboard.PasteboardType($0) }) != nil
            || pasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingContentsConformToTypes: [UTType.image.identifier]])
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
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(_placeMenuItem), name: NSApplication.didFinishLaunchingNotification, object: nil)
        center.addObserver(self, selector: #selector(_placeMenuItem), name: NSMenu.didBeginTrackingNotification, object: nil)
        center.addObserver(self, selector: #selector(_windowBecameKey), name: NSWindow.didBecomeKeyNotification, object: nil)
        _placeMenuItem()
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

    @objc private func _placeMenuItem() {
        guard let file = NSApp.mainMenu?.items.dropFirst().first?.submenu,
              !file.items.contains(where: { $0.identifier == NSMenuItem.importFromDeviceIdentifier }) else { return }
        let anchor = file.items.firstIndex { $0.title == String(localized: "New from Images…") }
        let item = NSMenuItem()
        item.identifier = NSMenuItem.importFromDeviceIdentifier
        file.insertItem(item, at: anchor.map { $0 + 1 } ?? file.items.count)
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
