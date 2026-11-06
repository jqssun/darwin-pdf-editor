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
        if let choice, choice.format.isImage, await !OptionsSheet.ask(
            "Save As…",
            on: presenter,
            content: { FormatPicker(choice: choice).pickerStyle(.inline) }
        ) { return false }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
        guard let folder = await DocumentPicker.present(picker, on: presenter).first else { return false }
        let access = folder.startAccessingSecurityScopedResource()
        defer { if access { folder.stopAccessingSecurityScopedResource() } }
        let file = folder.appendingPathComponent(name)
        let url = (choice?.types ?? types).first.map(file.appendingPathExtension(for:)) ?? file
        guard await _replaces(url, in: folder) else { return false }
        return await _write(url, progress: progress, work)
    }

    private func _replaces(_ url: URL, in folder: URL) async -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return true }
        let place = FileManager.default.displayName(atPath: folder.path)
        return await Confirm.ask(
            String(localized: "“\(url.lastPathComponent)” already exists. Do you want to replace it?"),
            info: String(localized: """
            A file or folder with the same name already exists in the folder “\(place)”. \
            Replacing it will overwrite its current contents.
            """),
            action: String(localized: "Replace"),
            on: presenter
        )
    }

    func _pick(multiple: Bool, message: String? = nil, prompt: String) async -> [URL] {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.pdf], asCopy: true)
        picker.allowsMultipleSelection = multiple
        return await DocumentPicker.present(picker, on: presenter)
    }

    func _fail(_ error: Error) {
        let info = (error as NSError).localizedRecoverySuggestion ?? ""
        Task { _ = await AlertPanel.show(error.localizedDescription, info: info, on: presenter) }
    }

    func print(from item: UIBarButtonItem) {
        guard let editor else { return }
        Task {
            guard await OptionsSheet.ask("Print…", on: presenter, content: { PrintScaleForm() }) else { return }
            PrintRenderer.present(PageDrawing(editor: editor), name: name, from: item, on: presenter)
        }
    }
}

private struct OptionsSheet<Content: View>: View {
    let action: LocalizedStringKey
    let content: Content
    let done: (Bool) -> Void

    static func ask(_ action: LocalizedStringKey, on presenter: Presenter?, @ViewBuilder content: () -> Content) async -> Bool {
        let content = content()
        var sheet: SheetHandle?
        let chosen = await withCheckedContinuation { result in
            var pending: CheckedContinuation<Bool, Never>? = result
            sheet = Sheet.show(OptionsSheet(action: action, content: content) { chosen in
                pending?.resume(returning: chosen)
                pending = nil
            }, on: presenter)
        }
        await sheet?.close()
        return chosen
    }

    var body: some View {
        Dialog(nil, confirm: action, onCancel: { done(false) }, onConfirm: { done(true) }) { content }
            .onDisappear { done(false) }
    }
}
#endif
