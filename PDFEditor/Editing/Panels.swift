import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
enum Sheet {
    static func show(_ content: some View, on window: NSWindow?) -> NSWindow {
        let sheet = NSWindow(contentViewController: NSHostingController(rootView: content))
        if let window {
            window.beginSheet(sheet)
        } else {
            sheet.makeKeyAndOrderFront(nil)
        }
        return sheet
    }

    static func present(_ content: (@escaping () -> Void) -> some View) {
        var sheet: NSWindow?
        sheet = show(content { sheet.map(close) }, on: NSApp.keyWindow ?? NSApp.mainWindow)
    }

    static func close(_ sheet: NSWindow) {
        if let parent = sheet.sheetParent {
            parent.endSheet(sheet)
        } else {
            sheet.close()
        }
    }
}

@MainActor
enum Popover {
    static func show(_ content: (@escaping () -> Void) -> some View) {
        guard let window = NSApp.keyWindow, let view = window.contentView else { return }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: content { [weak popover] in popover?.close() })
        let point = view.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        popover.show(relativeTo: CGRect(x: point.x - 1, y: point.y - 1, width: 2, height: 2), of: view, preferredEdge: .minY)
    }
}

@MainActor
enum ImagePicker {
    static func urls(message: String? = nil, prompt: String? = nil, multiple: Bool = false) -> [URL] {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = multiple
        message.map { panel.message = $0 }
        prompt.map { panel.prompt = $0 }
        return panel.runModal() == .OK ? panel.urls : []
    }

    static func image(message: String? = nil, prompt: String? = nil) -> NSImage? {
        urls(message: message, prompt: prompt).first.flatMap(NSImage.init(contentsOf:))
    }
}

@MainActor
enum Confirm {
    static func ask(_ message: String, info: String = "", action: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = info
        alert.addButton(withTitle: action)
        alert.addButton(withTitle: String(localized: "Cancel"))
        return alert.runModal() == .alertFirstButtonReturn
    }
}

@MainActor
enum PasswordPrompt {
    static func ask(_ name: String, in window: NSWindow?) async -> String? {
        let alert = NSAlert()
        alert.messageText = String(localized: "“\(name)” is password protected.")
        alert.informativeText = String(localized: "Enter password to unlock it.")
        let field = NSSecureTextField(frame: CGRect(x: 0, y: 0, width: 220, height: 22))
        alert.accessoryView = field
        alert.addButton(withTitle: String(localized: "OK"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.window.initialFirstResponder = field
        let response = if let window { await alert.beginSheetModal(for: window) } else { alert.runModal() }
        return response == .alertFirstButtonReturn ? field.stringValue : nil
    }
}
