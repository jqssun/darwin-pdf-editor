import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct ExportActions {
    let editor: DocumentEditor?
    let name: String
    let window = NSApp.mainWindow

    func export(_ format: ExportFormat) {
        guard let editor else { return }
        let panel = NSSavePanel()
        let choice = FormatChoice(format: format, panel: panel, pages: editor.doc.pageCount)
        let picker = NSHostingView(rootView: FormatPicker(choice: choice))
        picker.frame.size = picker.fittingSize
        panel.accessoryView = picker
        Task {
            guard let url = await _destination(panel, name: name) else { return }
            let format = choice.format
            let done = await _perform("Exporting…") {
                if format.isImage {
                    try await Exporter.writeImages(PageDrawing(editor: editor), as: format, to: url)
                } else {
                    let data = editor.store.data()
                    let password = editor.doc.password
                    try await Task.detached { try Exporter.write(data, password: password, as: format, to: url) }.value
                }
            }
            if done { UserDefaults.standard.set(format.rawValue, forKey: ExportFormat.lastKey) }
        }
    }

    func saveFlattened() {
        guard let editor, let copy = _copy(editor) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        Task {
            guard let url = await _destination(panel, name: name) else { return }
            await _perform("Flattening Document…") {
                let data = Flattener.flatten(copy)
                try await Task.detached { try data.write(to: url, options: .atomic) }.value
            }
        }
    }

    func reduceFileSize() {
        guard let editor, let copy = _copy(editor), DigitalSigning.confirmBreaking(editor.doc) else { return }
        var sheet: NSWindow?
        let view = ReduceSizeView(model: ReduceModel(source: copy.store.data(), password: editor.doc.password)) { reduced in
            sheet.map(Sheet.close)
            guard let reduced else { return }
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.pdf]
            Task {
                guard let url = await _destination(panel, name: name + String(localized: " (optimized)")) else { return }
                await _perform("Exporting…") { try reduced.write(to: url, options: .atomic) }
            }
        }
        sheet = Sheet.show(view, on: window)
    }

    func setPassword() {
        guard let editor, let copy = _copy(editor), DigitalSigning.confirmBreaking(editor.doc) else { return }
        let alert = NSAlert()
        alert.messageText = String(localized: "Set Password")
        alert.informativeText = String(localized: "Please type the password below.")
        let password = NSSecureTextField()
        let verify = NSSecureTextField()
        let grid = NSGridView(views: [
            [NSTextField(labelWithString: String(localized: "Password:")), password],
            [NSTextField(labelWithString: String(localized: "Verify:")), verify]
        ])
        grid.column(at: 1).width = 200
        alert.accessoryView = grid
        alert.addButton(withTitle: String(localized: "Set Password"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.window.initialFirstResponder = password
        Task {
            guard await _run(alert) == .alertFirstButtonReturn else { return }
            let secret = password.stringValue
            guard !secret.isEmpty else { return _fail(ExportError(errorDescription: String(localized: "Password is empty"))) }
            guard secret == verify.stringValue
            else { return _fail(ExportError(errorDescription: String(localized: "Passwords do not match"))) }
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.pdf]
            guard let url = await _destination(panel, name: name) else { return }
            let data = copy.store.data()
            let current = editor.doc.password
            await _perform("Exporting…") {
                try await Task.detached {
                    try Exporter.encrypted(data, password: secret, current: current).write(to: url, options: .atomic)
                }.value
            }
        }
    }

    func exportSummary(_ format: AnnotationSummary.Format) {
        guard let editor else { return }
        guard let summary = AnnotationSummary(editor: editor, name: name) else { return _fail(ExportError.noSummary) }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [format.type]
        Task {
            guard let url = await _destination(panel, name: name) else { return }
            let text = summary.render(format)
            await _perform("Exporting Annotation Summary…") { try Data(text.utf8).write(to: url, options: .atomic) }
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

    func mergeFiles() {
        let open = NSOpenPanel()
        open.allowedContentTypes = [.pdf]
        open.allowsMultipleSelection = true
        open.message = String(localized: "To merge files, press and hold ⌘ and select the files.")
        open.prompt = String(localized: "Merge")
        Task {
            guard await _run(open) == .OK, let first = open.urls.first else { return }
            var sources: [(data: Data, password: String)] = []
            var signed: Doc?
            for url in open.urls {
                guard let data = try? Data(contentsOf: url) else { return _fail(ExportError.mergeFailed) }
                do {
                    let (doc, password) = try await _unlock(data, name: url.lastPathComponent)
                    sources.append((data, password))
                    if signed == nil, doc.isSigned { signed = doc }
                } catch {
                    return _fail(error)
                }
            }
            if let signed, !DigitalSigning.confirmBreaking(signed) { return }
            let merging = sources
            guard let data = try? await Task.detached(operation: { try Exporter.merged(merging) }).value
            else { return _fail(ExportError.mergeFailed) }
            let save = NSSavePanel()
            save.allowedContentTypes = [.pdf]
            guard let url = await _destination(save, name: Exporter.mergedName(first.deletingPathExtension().lastPathComponent))
            else { return }
            await _perform("Exporting…") { try data.write(to: url, options: .atomic) }
        }
    }

    private func _unlock(_ data: Data, name: String) async throws -> (Doc, String) {
        do {
            return try (Doc(data: data), "")
        } catch is PDFFileReader.Locked {
            guard let password = await PasswordPrompt.ask(name, in: window), let doc = try? Doc(data: data, password: password)
            else { throw ExportError.incorrectPassword }
            return (doc, password)
        } catch {
            throw ExportError.mergeFailed
        }
    }

    private func _copy(_ editor: DocumentEditor) -> Doc? {
        let doc = editor.doc
        guard !editor.formFiller.signing.isPending else {
            _fail(ExportError.pendingSignature)
            return nil
        }
        guard let copy = try? Doc(data: doc.store.saved(), password: doc.password) else {
            _fail(CocoaError(.fileReadCorruptFile))
            return nil
        }
        doc.preparers.forEach { $0(copy) }
        return copy
    }

    private func _destination(_ panel: NSSavePanel, name: String) async -> URL? {
        panel.nameFieldStringValue = name
        panel.canCreateDirectories = true
        return await _run(panel) == .OK ? panel.url : nil
    }

    private func _run(_ panel: NSSavePanel) async -> NSApplication.ModalResponse {
        guard let window else { return panel.runModal() }
        return await panel.beginSheetModal(for: window)
    }

    private func _run(_ alert: NSAlert) async -> NSApplication.ModalResponse {
        guard let window else { return alert.runModal() }
        return await alert.beginSheetModal(for: window)
    }

    @discardableResult
    private func _perform(_ title: LocalizedStringKey, _ work: () async throws -> Void) async -> Bool {
        let sheet = Sheet.show(ProgressView(title).padding(24), on: window)
        let failure: Error?
        do {
            try await work()
            failure = nil
        } catch {
            failure = error
        }
        Sheet.close(sheet)
        guard let failure else { return true }
        _fail(failure)
        return false
    }

    private func _fail(_ error: Error) {
        let alert = NSAlert(error: error)
        if let window {
            alert.beginSheetModal(for: window)
        } else {
            alert.runModal()
        }
    }
}

@MainActor
final class FormatChoice: ObservableObject {
    @Published var format: ExportFormat {
        didSet { _apply() }
    }

    private weak var panel: NSSavePanel?
    private let pages: Int

    init(format: ExportFormat, panel: NSSavePanel, pages: Int) {
        self.format = format
        self.panel = panel
        self.pages = pages
        _apply()
    }

    private func _apply() {
        panel?.allowedContentTypes = format.isImage && pages > 1 ? [] : [format.type]
    }
}

struct FormatPicker: View {
    @ObservedObject var choice: FormatChoice

    var body: some View {
        Picker("File Format:", selection: $choice.format) {
            ForEach(choice.format.choices) { Text($0.title).tag($0) }
        }
        .fixedSize()
        .padding(12)
    }
}
