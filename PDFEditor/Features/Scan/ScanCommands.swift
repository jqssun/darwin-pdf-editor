import AppKit
import SwiftUI

struct ScanCommands: Commands {
    @FocusedObject private var model: ReaderModel?
    @Environment(\.newDocument) private var newDocument

    var body: some Commands {
        let open = _open
        let _ = ContinuityCamera.shared.install(open: open)
        CommandGroup(after: .newItem) {
            Button("New from Clipboard") {
                guard let data = ImagePDF.make(from: .general) else { return NSSound.beep() }
                open(data)
            }
            Button("New from Images…") {
                let urls = ImagePicker.urls(message: String(localized: "Select images to turn into PDF."), multiple: true)
                guard !urls.isEmpty, let data = ImagePDF.make(urls: urls) else { return }
                open(data)
            }
        }
        CommandMenu("Scan") {
            ForEach(ScanTool.allCases) { tool in
                Button(tool.name) {
                    guard let editor = model?.editor else { return }
                    editor.choose(.scan)
                    ScanSession.of(editor).tool = tool
                }
            }
            .disabled(model?.editor == nil)
        }
    }

    private func _open(_ data: Data) {
        newDocument { PDFFileDocument(data: data) }
    }
}
