import SwiftUI

struct ExportToolbar: View {
    @ObservedObject var editor: DocumentEditor
    @EnvironmentObject private var model: ReaderModel

    var body: some View {
        tool("to Word", icon: "doc.richtext", help: "Export PDF document to Word document", format: .word)
        tool("to Excel", icon: "tablecells", help: "Export PDF document to Excel spreadsheet", format: .excel)
        tool(
            "to PowerPoint",
            icon: "rectangle.on.rectangle.angled",
            help: "Export PDF document to PowerPoint presentation",
            format: .powerPoint
        )
        tool("to Image", icon: "photo", help: "Export PDF document to image(s)", format: .jpg)
        tool("to Text", icon: "doc.plaintext", help: "Export PDF document to text file", format: .text)
    }

    private func tool(_ title: LocalizedStringKey, icon: String, help: LocalizedStringKey, format: ExportFormat) -> some View {
        Button {
            ExportActions(editor: editor, name: model.fileName)
                .export(format.isImage ? .lastImage : format)
        } label: {
            Label(title, systemImage: icon)
        }
        .disabled(!format.isAvailable)
        .help(format.isAvailable ? help : ExportFormat.offlineHelp)
    }
}
