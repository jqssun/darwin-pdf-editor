import AppKit
import SwiftUI

@main
@MainActor
final class PDFEditorApp: NSObject, NSApplicationDelegate {
    static let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? ProcessInfo.processInfo.processName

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
        ContinuityCamera.shared.install(open: ScanCommands.open)
    }

    func applicationOpenUntitledFile(_ sender: NSApplication) -> Bool {
        NSDocumentController.shared.openDocument(nil)
        return true
    }

    @objc func showSettings(_ sender: Any?) {
        settings.makeKeyAndOrderFront(nil)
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

struct SettingsView: View {
    @AppStorage(PrivateKey.defaultsKey) private var prefix = PrivateKey.fallback
    @AppStorage(AKCompat.defaultsKey) private var compat = true
    @State private var draft = PrivateKey.prefix

    var body: some View {
        Form {
            Toggle("Preview compatibility", isOn: $compat)
            TextField("Private Key Prefix", text: $draft)
            Text(
                "Private keys are written as \(prefix)_Name, a second-class name per ISO 32000 Annex E. Use four ASCII characters except whitespace, # and delimiters."
            )
            .font(.footnote)
            .foregroundStyle(PrivateKey.isValid(draft) ? Color.secondary : Color.red)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        .frame(width: 380)
        .onChange(of: draft) { if PrivateKey.isValid($0) { prefix = $0 } }
    }
}
