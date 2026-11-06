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
            let picker = NSHostingView(rootView: _FormatAccessory(choice: choice, panel: panel))
            picker.frame.size = picker.fittingSize
            panel.accessoryView = picker
        }
        panel.allowedContentTypes = choice?.types ?? types
        panel.nameFieldStringValue = name
        panel.canCreateDirectories = true
        guard await _run(panel) == .OK, let url = panel.url else { return false }
        return await _write(url, progress: progress, work)
    }

    func reduceFileSize() async {
        guard let editor, let copy = _copy(editor), await DigitalSigning.confirmBreaking(editor.doc, on: presenter) else { return }
        var sheet: SheetHandle?
        let view = ReduceSizeView(model: ReduceModel(source: copy.store.data(), password: editor.doc.password)) { reduced in
            sheet?.close()
            guard let reduced else { return }
            Task {
                await _save(name + String(localized: " (optimized)"), types: [.pdf], progress: "Exporting…") { url in
                    try reduced.write(to: url, options: .atomic)
                }
            }
        }
        sheet = _sheet(view)
    }

    func _pick(multiple: Bool, message: String? = nil, prompt: String) async -> [URL] {
        let open = NSOpenPanel()
        open.allowedContentTypes = [.pdf]
        open.allowsMultipleSelection = multiple
        message.map { open.message = $0 }
        open.prompt = prompt
        return await _run(open) == .OK ? open.urls : []
    }

    func _fail(_ error: Error) {
        let alert = NSAlert(error: error)
        if let window = presenter {
            alert.beginSheetModal(for: window)
        } else {
            alert.runModal()
        }
    }

    func print() {
        guard let editor else { return }
        let operation = PrintSettings.operation(for: editor, name: name)
        if let window = presenter {
            operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
        } else {
            operation.run()
        }
    }

    private func _run(_ panel: NSSavePanel) async -> NSApplication.ModalResponse {
        guard let window = presenter else { return await Modal.run { panel.runModal() } }
        return await panel.beginSheetModal(for: window)
    }
}

private struct _FormatAccessory: View {
    @ObservedObject var choice: FormatChoice
    weak var panel: NSSavePanel?

    var body: some View {
        FormatPicker(choice: choice)
            .fixedSize()
            .padding(12)
            .onChange(of: choice.format) { _ in panel?.allowedContentTypes = choice.types }
    }
}
#endif
