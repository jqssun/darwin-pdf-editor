import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var onOpen: ((URL) -> Void)? {
        didSet { deliverPending() }
    }

    private var pending: [URL] = []

    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        pending.append(contentsOf: filenames.map { URL(fileURLWithPath: $0) })
        deliverPending()
    }

    private func deliverPending() {
        guard let onOpen, !pending.isEmpty else { return }
        let urls = pending
        pending.removeAll()
        urls.forEach(onOpen)
    }
}

@main
struct PDFEditorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = ReaderModel()

    var body: some Scene {
        WindowGroup {
            ReaderView(model: model)
                .frame(minWidth: 720, minHeight: 480)
                .onAppear {
                    delegate.onOpen = { url in
                        model.open(url: url)
                    }
                }
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open…") {
                    model.openPanel()
                }
                .keyboardShortcut("o")
            }
            CommandGroup(after: .toolbar) {
                Button("Zoom In") {
                    model.zoomIn()
                }
                .keyboardShortcut("=")
                Button("Zoom Out") {
                    model.zoomOut()
                }
                .keyboardShortcut("-")
                Button("Actual Size") {
                    model.setZoom(1)
                }
                .keyboardShortcut("0")
                Button("Fit Width") {
                    model.fitWidth()
                }
            }
        }
    }
}
