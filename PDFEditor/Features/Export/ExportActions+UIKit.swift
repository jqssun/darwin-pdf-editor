#if os(iOS)
import SwiftUI
import UIKit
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
        if let choice, await !OptionsSheet.ask("Save As…", content: { FormatPicker(choice: choice).pickerStyle(.inline) }) { return false }
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? files.removeItem(at: folder) }
        do {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            _fail(error)
            return false
        }
        let file = folder.appendingPathComponent(name)
        let url = (choice?.types ?? types).first.map(file.appendingPathExtension(for:)) ?? file
        guard await _write(url, progress: progress, work) else { return false }
        _ = await DocumentPicker.present(UIDocumentPickerViewController(forExporting: [url], asCopy: false))
        return true
    }

    func _pick(multiple: Bool, message: String? = nil, prompt: String) async -> [URL] {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.pdf], asCopy: true)
        picker.allowsMultipleSelection = multiple
        return await DocumentPicker.present(picker)
    }

    func _sheet(_ view: some View) -> SheetHandle {
        Sheet.show(view)
    }

    func _fail(_ error: Error) {
        let info = (error as NSError).localizedRecoverySuggestion ?? ""
        Task { _ = await Alert.show(error.localizedDescription, info: info) }
    }

    func print() {
        guard let editor else { return }
        Task {
            guard await OptionsSheet.ask("Print…", content: { PrintScaleForm() }) else { return }
            PrintRenderer.present(PageDrawing(editor: editor), name: name)
        }
    }
}

private struct OptionsSheet<Content: View>: View {
    let action: LocalizedStringKey
    let content: Content
    let done: (Bool) -> Void

    static func ask(_ action: LocalizedStringKey, @ViewBuilder content: () -> Content) async -> Bool {
        let content = content()
        var sheet: SheetHandle?
        let chosen = await withCheckedContinuation { result in
            var pending: CheckedContinuation<Bool, Never>? = result
            sheet = Sheet.show(OptionsSheet(action: action, content: content) { chosen in
                pending?.resume(returning: chosen)
                pending = nil
            })
        }
        await sheet?.close()
        return chosen
    }

    var body: some View {
        VStack(spacing: 0) {
            Form { content }
            HStack {
                Spacer()
                Button("Cancel") { done(false) }
                    .keyboardShortcut(.cancelAction)
                Button(action) { done(true) }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(20)
        }
        .onDisappear { done(false) }
    }
}
#endif
