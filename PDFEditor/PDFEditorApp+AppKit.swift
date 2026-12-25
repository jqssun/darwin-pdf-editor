#if os(macOS)
import AppKit
import SwiftUI

typealias AppTarget = PDFEditorApp

@main
@MainActor
final class PDFEditorApp: NSObject, NSApplicationDelegate {
    private lazy var settings = Self._settings()

    static func main() {
        let delegate = PDFEditorApp()
        NSApplication.shared.delegate = delegate
        withExtendedLifetime(delegate) {
            _ = NSApplicationMain(CommandLine.argc, CommandLine.unsafeArgv)
        }
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.make()
        ContinuityCamera.shared.install(open: open(untitled:))
        MCPServer.shared.restore()
    }

    func applicationOpenUntitledFile(_ sender: NSApplication) -> Bool {
        NSDocumentController.shared.openDocument(nil)
        return true
    }

    var presenter: Presenter? {
        NSApp.mainWindow
    }

    @objc func showSettings(_ sender: Any?) {
        settings.makeKeyAndOrderFront(nil)
    }

    func open(untitled data: Data) {
        let controller = NSDocumentController.shared
        guard let type = controller.defaultType,
              let document = try? controller.makeUntitledDocument(ofType: type) as? PDFFileDocument else { return }
        document.data = data
        controller.addDocument(document)
        document.makeWindowControllers()
        document.showWindows()
    }

    private static func _settings() -> NSWindow {
        let host = NSHostingController(rootView: SettingsView())
        host.sizingOptions = .preferredContentSize
        let window = NSWindow(contentViewController: host)
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.title = String(localized: "\(name) Settings")
        window.tabbingMode = .disallowed
        window.collectionBehavior = [.fullScreenNone, .fullScreenDisallowsTiling]
        window.isReleasedWhenClosed = false
        window.center()
        window.setFrameAutosaveName("PDFEditor.settings")
        return window
    }
}
#endif
