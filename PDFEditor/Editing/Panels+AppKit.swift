#if os(macOS)
import AppKit
import SwiftUI
import UniformTypeIdentifiers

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

extension NSView {
    var presenter: Presenter? {
        window
    }
}

extension Sheet {
    static func show(_ content: some View, on window: Presenter?) -> SheetHandle {
        let host = NSHostingController(rootView: content)
        host.sizingOptions = .preferredContentSize
        let sheet = NSWindow(contentViewController: host)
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
    static func show(from view: NSView, rect: CGRect?, _ content: (@escaping () -> Void) -> some View) {
        guard view.window != nil else { return }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: content { [weak popover] in popover?.close() })
        let rect = rect ?? CGRect(x: view.bounds.midX - 1, y: view.bounds.midY - 1, width: 2, height: 2)
        popover.show(relativeTo: rect, of: view, preferredEdge: view.isFlipped ? .maxY : .minY)
    }
}

struct _AnchorView: NSViewRepresentable {
    let anchor: PopoverAnchor

    func makeNSView(context: Context) -> NSView {
        let view = _Passthrough()
        anchor.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        anchor.view = view
    }
}

private final class _Passthrough: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}

extension FilePicker {
    static func urls(
        _ types: [UTType],
        message: String? = nil,
        prompt: String? = nil,
        multiple: Bool = false,
        on presenter: Presenter?
    ) async -> [URL] {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = types
        panel.allowsMultipleSelection = multiple
        message.map { panel.message = $0 }
        prompt.map { panel.prompt = $0 }
        return await Modal.run { panel.runModal() } == .OK ? panel.urls : []
    }
}

extension ImagePicker {
    static func urls(
        message: String? = nil,
        prompt: String? = nil,
        multiple: Bool = false,
        on presenter: Presenter?,
        from view: NSView? = nil,
        rect: CGRect? = nil
    ) async -> [URL] {
        await FilePicker.urls([.image], message: message, prompt: prompt, multiple: multiple, on: presenter)
    }
}

extension AlertPanel {
    static func show(
        _ message: String,
        info: String = "",
        buttons: [String] = [],
        style: AlertStyle = .warning,
        suppressible: Bool = false,
        on window: Presenter?
    ) async -> (index: Int, suppressed: Bool) {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = info
        alert.alertStyle = NSAlert.Style(style)
        buttons.forEach { alert.addButton(withTitle: $0) }
        alert.showsSuppressionButton = suppressible
        let response = if let window, window.attachedSheet == nil {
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
    static func ask(_ name: String, on window: Presenter?) async -> String? {
        let alert = NSAlert()
        alert.messageText = _title(name)
        alert.informativeText = _info
        let field = NSSecureTextField(frame: CGRect(x: 0, y: 0, width: 220, height: 22))
        alert.accessoryView = field
        alert.addButton(withTitle: String(localized: "OK"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.window.initialFirstResponder = field
        let response = if let window {
            await alert.beginSheetModal(for: window)
        } else {
            await Modal.run { alert.runModal() }
        }
        return response == .alertFirstButtonReturn ? field.stringValue : nil
    }
}
#endif
