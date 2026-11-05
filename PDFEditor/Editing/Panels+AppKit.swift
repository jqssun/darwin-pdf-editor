#if os(macOS)
import AppKit
import SwiftUI

@MainActor
enum Modal {
    static func run<T: Sendable>(_ body: @escaping @MainActor () -> T) async -> T {
        await withCheckedContinuation { done in
            RunLoop.main.perform(inModes: [.common]) {
                done.resume(returning: MainActor.assumeIsolated(body))
            }
        }
    }
}

extension Sheet {
    static func show(_ content: some View, on window: NSWindow? = NSApp.keyWindow ?? NSApp.mainWindow) -> SheetHandle {
        let sheet = NSWindow(contentViewController: NSHostingController(rootView: content))
        if let window {
            window.beginSheet(sheet)
        } else {
            sheet.makeKeyAndOrderFront(nil)
        }
        return SheetHandle { done in
            if let parent = sheet.sheetParent {
                parent.endSheet(sheet)
            } else {
                sheet.close()
            }
            done()
        }
    }
}

extension Popover {
    static func show(_ content: (@escaping () -> Void) -> some View) {
        guard let window = NSApp.keyWindow, let view = window.contentView else { return }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: content { [weak popover] in popover?.close() })
        let point = view.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        popover.show(relativeTo: CGRect(x: point.x - 1, y: point.y - 1, width: 2, height: 2), of: view, preferredEdge: .minY)
    }
}

extension ImagePicker {
    static func urls(message: String? = nil, prompt: String? = nil, multiple: Bool = false) async -> [URL] {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = multiple
        message.map { panel.message = $0 }
        prompt.map { panel.prompt = $0 }
        return await Modal.run { panel.runModal() } == .OK ? panel.urls : []
    }
}

extension Alert {
    static func show(
        _ message: String,
        info: String = "",
        buttons: [String] = [],
        style: AlertStyle = .warning,
        suppressible: Bool = false
    ) async -> (index: Int, suppressed: Bool) {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = info
        alert.alertStyle = NSAlert.Style(style)
        buttons.forEach { alert.addButton(withTitle: $0) }
        alert.showsSuppressionButton = suppressible
        let response = if let window = NSApp.keyWindow, window.attachedSheet == nil {
            await alert.beginSheetModal(for: window)
        } else {
            await Modal.run { alert.runModal() }
        }
        return (response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue, alert.suppressionButton?.state == .on)
    }
}

extension NSAlert.Style {
    init(_ style: AlertStyle) {
        self = switch style {
        case .warning: .warning
        case .informational: .informational
        case .critical: .critical
        }
    }
}

extension PasswordPrompt {
    static func ask(_ name: String, sheet: Bool = true) async -> String? {
        let alert = NSAlert()
        alert.messageText = _title(name)
        alert.informativeText = _info
        let field = NSSecureTextField(frame: CGRect(x: 0, y: 0, width: 220, height: 22))
        alert.accessoryView = field
        alert.addButton(withTitle: String(localized: "OK"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.window.initialFirstResponder = field
        let response = if sheet, let window = NSApp.mainWindow {
            await alert.beginSheetModal(for: window)
        } else {
            await Modal.run { alert.runModal() }
        }
        return response == .alertFirstButtonReturn ? field.stringValue : nil
    }
}
#endif
