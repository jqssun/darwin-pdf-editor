import AppKit

@MainActor
enum ExportCommands {
    static var nodes: [MenuNode] {
        let reader = ReaderWindowController.self
        return [
            .command(String(localized: "Save as Flattened…"), #selector(reader.saveFlattened(_:))),
            .command(String(localized: "Reduce File Size…"), #selector(reader.reduceFileSize(_:))),
            .submenu(String(localized: "Export To"), validate: #selector(reader.export(_:)), [
                .command(String(localized: "Word Document…"), #selector(reader.export(_:)), tag: ExportFormat.word.tag),
                .command(String(localized: "Image…"), #selector(reader.exportImage(_:))),
                .command(String(localized: "Text…"), #selector(reader.export(_:)), tag: ExportFormat.text.tag),
                .command(String(localized: "HTML…"), #selector(reader.export(_:)), tag: ExportFormat.html.tag),
                .command(String(localized: "Rich Text Format…"), #selector(reader.export(_:)), tag: ExportFormat.rtf.tag)
            ]),
            .submenu(String(localized: "Export Annotation Summary as…"), validate: #selector(reader.exportSummary(_:)), [
                .command(String(localized: "HTML"), #selector(reader.exportSummary(_:)), tag: AnnotationSummary.Format.html.tag),
                .command(String(localized: "Text"), #selector(reader.exportSummary(_:)), tag: AnnotationSummary.Format.text.tag),
                .command(String(localized: "Markdown"), #selector(reader.exportSummary(_:)), tag: AnnotationSummary.Format.markdown.tag)
            ]),
            .command(String(localized: "Merge Files…"), #selector(PDFEditorApp.mergeFiles(_:))),
            .command(String(localized: "Edit Permissions…"), #selector(reader.editPermissions(_:)))
        ]
    }

    static var print: MenuNode {
        .command(String(localized: "Print…"), #selector(ReaderWindowController.printDocument(_:)), key: "p")
    }
}

extension ReaderWindowController {
    private var _actions: ExportActions {
        ExportActions(editor: model.editor, name: model.fileName)
    }

    @objc func saveFlattened(_ sender: Any?) {
        _actions.saveFlattened()
    }

    @objc func reduceFileSize(_ sender: Any?) {
        _actions.reduceFileSize()
    }

    @objc func export(_ sender: NSMenuItem) {
        _actions.export(ExportFormat(tag: sender.tag))
    }

    @objc func exportImage(_ sender: Any?) {
        _actions.export(.lastImage)
    }

    @objc func exportSummary(_ sender: NSMenuItem) {
        _actions.exportSummary(AnnotationSummary.Format(tag: sender.tag))
    }

    @objc func editPermissions(_ sender: Any?) {
        _actions.editPermissions()
    }

    @objc func printDocument(_ sender: Any?) {
        _actions.print()
    }
}

extension PDFEditorApp {
    @objc func mergeFiles(_ sender: Any?) {
        ExportActions(editor: nil, name: "").mergeFiles()
    }
}
