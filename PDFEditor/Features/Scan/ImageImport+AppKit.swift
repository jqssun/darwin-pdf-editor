#if os(macOS)
import AppKit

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
        guard let data = ImagePDF.make(from: Clipboard(pasteboard)), let open else { return false }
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
