import SwiftUI

@main
struct PDFEditorApp: App {
    var body: some Scene {
        DocumentGroup(newDocument: { PDFFileDocument() }) { file in
            ReaderView(
                document: file.document,
                name: file.fileURL?.deletingPathExtension().lastPathComponent ?? String(localized: "Untitled")
            )
            .frame(minWidth: 720, minHeight: 480)
        }
        .defaultWindowPlacement { _, _ in WindowPlacement(size: ReaderModel.windowSize) }
        .commands {
            InspectorCommands()
            EditorCommands()
            ToolsCommands()
            EditCommands()
            FindCommands()
            ExportCommands()
            ScanCommands()
        }
        Settings {
            SettingsView()
        }
    }
}

struct SettingsView: View {
    @AppStorage(PrivateKey.defaultsKey) private var prefix = PrivateKey.fallback
    @State private var draft = PrivateKey.prefix

    var body: some View {
        Form {
            TextField("Private Key Prefix", text: $draft)
            Text(
                "Private keys are written as \(prefix)_Name, a second-class name per ISO 32000 Annex E. Use four ASCII characters except whitespace, # and delimiters."
            )
            .font(.footnote)
            .foregroundStyle(PrivateKey.isValid(draft) ? Color.secondary : Color.red)
        }
        .padding(20)
        .frame(width: 380)
        .onChange(of: draft) { if PrivateKey.isValid($1) { prefix = $1 } }
    }
}

struct EditorCommands: Commands {
    @FocusedObject private var model: ReaderModel?

    var body: some Commands {
        CommandGroup(before: .toolbar) {
            if let model {
                ViewModeMenu(model: model)
                Divider()
            }
        }
        CommandGroup(after: .toolbar) {
            Button("Zoom In") { model?.zoomIn() }
                .keyboardShortcut("=")
            Button("Zoom Out") { model?.zoomOut() }
                .keyboardShortcut("-")
            Button("Actual Size") { model?.setZoom(1) }
                .keyboardShortcut("0")
            Button("Fit Width") { model?.fitWidth() }
                .keyboardShortcut("9")
            Button("Fit Page") { model?.fitPage() }
                .keyboardShortcut("8")
            Divider()
            ForEach(EditorMode.allCases) { mode in
                Button(mode.title) { model?.editor?.choose(mode) }
            }
            Button("Hide Tools") { model?.editor?.choose(nil) }
        }
    }
}

struct ToolsCommands: Commands {
    @FocusedObject private var editor: DocumentEditor?
    @FocusedObject private var model: ReaderModel?

    var body: some Commands {
        CommandMenu("Tools") {
            ForEach(EditorMode.allCases) { mode in
                Menu(mode.title) {
                    if let editor { _items(mode, editor) }
                }
                .disabled(editor == nil)
            }
            Divider()
            Menu("Arrange") {
                if let editor { ArrangeMenu(editor: editor) }
            }
            .disabled(editor == nil)
            Divider()
            _bookmark
        }
    }

    private var _bookmark: some View {
        let page = model?.currentPage ?? 0
        return Button("Add Bookmark") { editor?.bookmark([page], true) }
            .keyboardShortcut(editor?.mode == .edit ? nil : KeyboardShortcut("d"))
            .disabled(editor == nil || model?.contactSheet != false)
    }

    @ViewBuilder private func _items(_ mode: EditorMode, _ editor: DocumentEditor) -> some View {
        switch mode {
        case .annotate: AnnotateMenu(editor: editor)
        case .edit: EditMenu(editor: editor)
        case .forms: FormsMenu(editor: editor)
        case .scan: ScanMenu(editor: editor)
        case .measure: MeasureMenu(editor: editor)
        }
    }
}
