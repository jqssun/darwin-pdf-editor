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
        .commands {
            EditorCommands()
            AnnotateCommands()
            EditCommands()
            ExportCommands()
            ScanCommands()
            FormsCommands()
        }
    }
}

struct EditorCommands: Commands {
    @FocusedObject private var model: ReaderModel?

    var body: some Commands {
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
