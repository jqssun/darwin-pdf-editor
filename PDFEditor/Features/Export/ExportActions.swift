import AppKit
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct ExportActions {
    let editor: DocumentEditor?
    let name: String
    let window = NSApp.mainWindow

    private var document: PDFDocument? {
        editor?.document
    }

    func export(_ format: ExportFormat) {
        guard let document, format.isAvailable else { return }
        let panel = NSSavePanel()
        let choice = FormatChoice(format: format, panel: panel, pages: document.pageCount)
        let picker = NSHostingView(rootView: FormatPicker(choice: choice))
        picker.frame.size = picker.fittingSize
        panel.accessoryView = picker
        Task {
            guard let url = await _destination(panel, name: name), let data = document.fileData else { return }
            let format = choice.format
            if await _perform("Exporting...", { try Exporter.write(data, as: format, to: url) }) {
                UserDefaults.standard.set(format.rawValue, forKey: ExportFormat.lastKey)
            }
        }
    }

    func saveFlattened(suffix: String? = nil) {
        guard let document else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        Task {
            guard let url = await _destination(panel, name: [name, suffix].compactMap(\.self).joined(separator: " ")),
                  let data = document.fileData else { return }
            await _perform("Flattening Document...") {
                guard let flat = Flattener.flatten(data)?.fileData else { throw ExportError.cannotFlatten }
                try flat.write(to: url, options: .atomic)
            }
        }
    }

    func reduceFileSize() {
        guard let data = document?.fileData else { return }
        var sheet: NSWindow?
        let view = ReduceSizeView(model: ReduceModel(source: data)) { reduced in
            sheet.map(Sheet.close)
            guard let reduced else { return }
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.pdf]
            Task {
                guard let url = await _destination(panel, name: name + String(localized: " (optimized)")) else { return }
                await _perform("Exporting...") { try reduced.write(to: url, options: .atomic) }
            }
        }
        sheet = Sheet.show(view, on: window)
    }

    func setPassword() {
        guard let document else { return }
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
            guard let url = await _destination(panel, name: name), let data = document.fileData else { return }
            await _perform("Exporting...") {
                guard let locked = Exporter.encrypted(data, password: secret) else { throw CocoaError(.fileWriteUnknown) }
                try locked.write(to: url, options: .atomic)
            }
        }
    }

    func exportSummary(_ format: AnnotationSummary.Format) {
        guard let document else { return }
        guard let summary = AnnotationSummary(document: document, name: name) else { return _fail(ExportError.noSummary) }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [format.type]
        Task {
            guard let url = await _destination(panel, name: name) else { return }
            let text = summary.render(format)
            await _perform("Exporting annotation summary...") { try Data(text.utf8).write(to: url, options: .atomic) }
        }
    }

    func print() {
        guard let document, let operation = PrintSettings.operation(for: document, name: name) else { return }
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
            var documents: [PDFDocument] = []
            for url in open.urls {
                guard let document = PDFDocument(url: url) else { return _fail(ExportError.mergeFailed) }
                if document.isLocked {
                    guard await _unlock(document, name: url.lastPathComponent) else { return _fail(ExportError.incorrectPassword) }
                }
                documents.append(document)
            }
            guard let data = Exporter.merged(documents) else { return _fail(ExportError.mergeFailed) }
            let save = NSSavePanel()
            save.allowedContentTypes = [.pdf]
            guard let url = await _destination(save, name: Exporter.mergedName(first.deletingPathExtension().lastPathComponent))
            else { return }
            await _perform("Exporting...") { try data.write(to: url, options: .atomic) }
        }
    }

    private func _unlock(_ document: PDFDocument, name: String) async -> Bool {
        let alert = NSAlert()
        alert.messageText = String(localized: "“\(name)” is password protected.")
        alert.informativeText = String(localized: "Enter password to unlock it.")
        let field = NSSecureTextField(frame: CGRect(x: 0, y: 0, width: 220, height: 22))
        alert.accessoryView = field
        alert.addButton(withTitle: String(localized: "OK"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.window.initialFirstResponder = field
        return await _run(alert) == .alertFirstButtonReturn && document.unlock(withPassword: field.stringValue)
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
    private func _perform(_ title: LocalizedStringKey, _ work: @escaping @Sendable () throws -> Void) async -> Bool {
        let sheet = Sheet.show(ProgressView(title).padding(24), on: window)
        let result = await Task.detached { Result { try work() } }.value
        Sheet.close(sheet)
        guard case let .failure(error) = result else { return true }
        _fail(error)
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
