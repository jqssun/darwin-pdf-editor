import SwiftUI

struct ExportCommands: Commands {
    @FocusedObject private var model: ReaderModel?

    var body: some Commands {
        CommandGroup(after: .saveItem) {
            Group {
                Button("Save as Flattened…") { actions.saveFlattened() }
                Button("Reduce File Size...") { actions.reduceFileSize() }
                Menu("Export To") {
                    Button("Word Document...") { actions.export(.word) }
                    Button("Excel Spreadsheet...") { actions.export(.excel) }
                        .disabled(!ExportFormat.excel.isAvailable)
                        .help(ExportFormat.offlineHelp)
                    Button("PowerPoint Presentation...") { actions.export(.powerPoint) }
                        .disabled(!ExportFormat.powerPoint.isAvailable)
                        .help(ExportFormat.offlineHelp)
                    Button("Image...") { actions.export(.lastImage) }
                    Button("Text...") { actions.export(.text) }
                    Button("HTML...") { actions.export(.html) }
                    Button("Rich Text Format...") { actions.export(.rtf) }
                }
                Menu("Export Annotation Summary as…") {
                    Button("HTML") { actions.exportSummary(.html) }
                    Button("Text") { actions.exportSummary(.text) }
                    Button("Markdown") { actions.exportSummary(.markdown) }
                }
            }
            .disabled(model?.editor == nil)
            Button("Merge Files...") { actions.mergeFiles() }
            Button("Set Password...") { actions.setPassword() }
                .disabled(model?.editor == nil)
        }
        CommandGroup(replacing: .printItem) {
            Button("Print…") { actions.print() }
                .keyboardShortcut("p")
                .disabled(model?.editor?.document.allowsPrinting != true)
        }
    }

    private var actions: ExportActions {
        ExportActions(editor: model?.editor, name: model?.fileName ?? "")
    }
}
