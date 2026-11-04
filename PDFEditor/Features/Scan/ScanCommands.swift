import AppKit

@MainActor
enum ScanCommands {
    static var nodes: [MenuNode] {
        let device = NSMenuItem()
        device.identifier = NSMenuItem.importFromDeviceIdentifier
        return [
            .command(String(localized: "New from Clipboard"), #selector(PDFEditorApp.newFromClipboard(_:))),
            .command(String(localized: "New from Images…"), #selector(PDFEditorApp.newFromImages(_:))),
            .system(device)
        ]
    }

    static func open(_ data: Data) {
        let controller = NSDocumentController.shared
        guard let type = controller.defaultType,
              let document = try? controller.makeUntitledDocument(ofType: type) as? PDFFileDocument else { return }
        document.data = data
        controller.addDocument(document)
        document.makeWindowControllers()
        document.showWindows()
    }
}

@MainActor
enum ScanMenu {
    static var nodes: [MenuNode] {
        ScanTool.allCases.map { .command($0.name, #selector(ReaderWindowController.scanTool(_:)), tag: $0.tag) }
    }
}

extension PDFEditorApp {
    @objc func newFromClipboard(_ sender: Any?) {
        guard let data = ImagePDF.make(from: .general) else { return NSSound.beep() }
        ScanCommands.open(data)
    }

    @objc func newFromImages(_ sender: Any?) {
        let urls = ImagePicker.urls(message: String(localized: "Select images to turn into PDF."), multiple: true)
        guard !urls.isEmpty, let data = ImagePDF.make(urls: urls) else { return }
        ScanCommands.open(data)
    }
}

extension ReaderWindowController {
    @objc func scanTool(_ sender: NSMenuItem) {
        model.editor?.session(ScanSession.self).select(ScanTool(tag: sender.tag))
    }
}
