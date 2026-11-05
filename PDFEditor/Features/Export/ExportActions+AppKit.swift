#if os(macOS)
import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension ExportActions {
    @discardableResult
    func _save(
        _ name: String,
        types: [UTType] = [],
        choice: FormatChoice? = nil,
        progress: LocalizedStringKey? = nil,
        _ work: (URL) async throws -> Void
    ) async -> Bool {
        let panel = NSSavePanel()
        if let choice {
            let picker = NSHostingView(rootView: FormatPicker(choice: choice).fixedSize().padding(12))
            picker.frame.size = picker.fittingSize
            panel.accessoryView = picker
            choice.panel = panel
        } else {
            panel.allowedContentTypes = types
        }
        panel.nameFieldStringValue = name
        panel.canCreateDirectories = true
        guard await _run(panel) == .OK, let url = panel.url else { return false }
        return await _write(url, progress: progress, work)
    }

    func _pick(multiple: Bool, message: String? = nil, prompt: String) async -> [URL] {
        let open = NSOpenPanel()
        open.allowedContentTypes = [.pdf]
        open.allowsMultipleSelection = multiple
        message.map { open.message = $0 }
        open.prompt = prompt
        return await _run(open) == .OK ? open.urls : []
    }

    func _sheet(_ view: some View) -> SheetHandle {
        Sheet.show(view, on: window)
    }

    func _fail(_ error: Error) {
        let alert = NSAlert(error: error)
        if let window {
            alert.beginSheetModal(for: window)
        } else {
            alert.runModal()
        }
    }

    func print() {
        guard let editor else { return }
        let operation = PrintSettings.operation(for: editor, name: name)
        if let window {
            operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
        } else {
            operation.run()
        }
    }

    private func _run(_ panel: NSSavePanel) async -> NSApplication.ModalResponse {
        guard let window else { return await Modal.run { panel.runModal() } }
        return await panel.beginSheetModal(for: window)
    }
}
#endif
