import SwiftUI
import UniformTypeIdentifiers

@MainActor
extension ExportActions {
    init(_ editor: DocumentEditor) {
        self.init(editor: editor, name: editor.model?.fileName ?? "", presenter: editor.presenter)
    }
}

@MainActor
struct ExportActions {
    let editor: DocumentEditor?
    let name: String
    let presenter: Presenter?

    func export(_ format: ExportFormat) {
        guard let editor else { return }
        let choice = FormatChoice(format: format, pages: editor.doc.pageCount)
        Task {
            let done = await _save(name, choice: choice, progress: "Exporting…") { url in
                let format = choice.format
                if format.isImage {
                    try await Exporter.writeImages(PageDrawing(editor: editor), as: format, to: url)
                } else {
                    let data = editor.store.data()
                    let password = editor.doc.password
                    try await Task.detached { try Exporter.write(data, password: password, as: format, to: url) }.value
                }
            }
            if done { UserDefaults.standard.set(choice.format.rawValue, forKey: ExportFormat.lastKey) }
        }
    }

    func saveFlattened() {
        guard let editor, let copy = _copy(editor) else { return }
        Task {
            await _save(name, types: [.pdf], progress: "Flattening Document…") { url in
                let data = Flattener.flatten(copy)
                try await Task.detached { try data.write(to: url, options: .atomic) }.value
            }
        }
    }

    func editPermissions() async {
        guard let editor, let copy = _copy(editor), await DigitalSigning.confirmBreaking(editor.doc, on: presenter) else { return }
        var sheet: SheetHandle?
        let view = PermissionsSheet(permissions: editor.doc.permissions) { protection in
            sheet?.close()
            guard let protection else { return }
            let data = copy.store.data()
            let current = editor.doc.password
            Task {
                await _save(name, types: [.pdf], progress: "Exporting…") { url in
                    try await Task.detached {
                        try Exporter.protected(data, protection, current: current).write(to: url, options: .atomic)
                    }.value
                }
            }
        }
        sheet = _sheet(view)
    }

    func exportSummary(_ format: AnnotationSummary.Format) {
        guard let editor else { return }
        guard let summary = AnnotationSummary(editor: editor, name: name) else { return _fail(ExportError.noSummary) }
        Task {
            await _save(name, types: [format.type], progress: "Exporting Annotation Summary…") { url in
                try Data(summary.render(format).utf8).write(to: url, options: .atomic)
            }
        }
    }

    func mergeFiles() {
        Task {
            let urls = await _pick(
                multiple: true,
                message: String(localized: "To merge files, press and hold ⌘ and select the files."),
                prompt: String(localized: "Merge")
            )
            guard let first = urls.first else { return }
            var sources: [(data: Data, password: String)] = []
            var signed: Doc?
            for url in urls {
                guard let data = try? Data(contentsOf: url) else { return _fail(ExportError.mergeFailed) }
                do {
                    let (doc, password) = try await _unlock(data, name: url.lastPathComponent)
                    sources.append((data, password))
                    if signed == nil, doc.isSigned { signed = doc }
                } catch {
                    return _fail(error)
                }
            }
            if let signed, await !DigitalSigning.confirmBreaking(signed, on: presenter) { return }
            let merging = sources
            guard let data = try? await Task.detached(operation: { try Exporter.merged(merging) }).value
            else { return _fail(ExportError.mergeFailed) }
            let name = Exporter.mergedName(first.deletingPathExtension().lastPathComponent)
            await _save(name, types: [.pdf], progress: "Exporting…") { try data.write(to: $0, options: .atomic) }
        }
    }

    func saveImage(_ image: CGImage, page index: Int) {
        let title = String(localized: "Image from \(name), page \(index + 1)")
        Task { await _save(title, types: [.png]) { try? image.data(as: .png)?.write(to: $0) } }
    }

    func extract(_ data: Data, name: String) {
        Task { await _save(name, types: [.pdf]) { try data.write(to: $0, options: .atomic) } }
    }

    func pickDocument() async -> Doc? {
        guard let url = await _pick(multiple: false, prompt: String(localized: "Add")).first else { return nil }
        do {
            guard let data = try? Data(contentsOf: url) else { throw ExportError.mergeFailed }
            return try await _unlock(data, name: url.lastPathComponent).0
        } catch {
            _fail(error)
            return nil
        }
    }

    private func _unlock(_ data: Data, name: String) async throws -> (Doc, String) {
        do {
            return try (Doc(data: data), "")
        } catch is PDFFileReader.Locked {
            guard let password = await PasswordPrompt.ask(name, on: presenter), let doc = try? Doc(data: data, password: password)
            else { throw ExportError.incorrectPassword }
            return (doc, password)
        } catch {
            throw ExportError.mergeFailed
        }
    }

    func _copy(_ editor: DocumentEditor) -> Doc? {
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

    func _sheet(_ view: some View) -> SheetHandle {
        Sheet.show(view, on: presenter)
    }

    func _write(_ url: URL, progress: LocalizedStringKey?, _ work: (URL) async throws -> Void) async -> Bool {
        let sheet = progress.map { _sheet(ProgressView($0).padding(24)) }
        var failure: Error?
        do {
            try await work(url)
        } catch {
            failure = error
        }
        await sheet?.close()
        failure.map(_fail)
        return failure == nil
    }
}

@MainActor
final class FormatChoice: ObservableObject {
    @Published var format: ExportFormat
    private let pages: Int

    init(format: ExportFormat, pages: Int) {
        self.format = format
        self.pages = pages
    }

    var types: [UTType] {
        format.isImage && pages > 1 ? [] : [format.type]
    }
}

struct FormatPicker: View {
    @ObservedObject var choice: FormatChoice

    var body: some View {
        Picker("File Format:", selection: $choice.format) {
            ForEach(choice.format.choices) { Text($0.title).tag($0) }
        }
    }
}
