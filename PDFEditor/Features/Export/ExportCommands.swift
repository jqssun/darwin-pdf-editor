import Foundation

@MainActor
enum ExportCommands {
    static var nodes: [MenuNode] {
        let reader = ReaderController.self
        return [.command(String(localized: "Save as Flattened…"), #selector(reader.saveFlattened(_:)))] + _reduce + [
            .submenu(String(localized: "Export To"), validate: #selector(reader.exportTo(_:)), _word + [
                .command(String(localized: "Image…"), #selector(reader.exportImage(_:))),
                .command(String(localized: "Text…"), #selector(reader.exportTo(_:)), tag: ExportFormat.text.tag),
                .command(String(localized: "HTML…"), #selector(reader.exportTo(_:)), tag: ExportFormat.html.tag),
                .command(String(localized: "Rich Text Format…"), #selector(reader.exportTo(_:)), tag: ExportFormat.rtf.tag)
            ]),
            .submenu(String(localized: "Export Annotation Summary as…"), validate: #selector(reader.exportSummary(_:)), [
                .command(String(localized: "HTML"), #selector(reader.exportSummary(_:)), tag: AnnotationSummary.Format.html.tag),
                .command(String(localized: "Text"), #selector(reader.exportSummary(_:)), tag: AnnotationSummary.Format.text.tag),
                .command(String(localized: "Markdown"), #selector(reader.exportSummary(_:)), tag: AnnotationSummary.Format.markdown.tag)
            ]),
            merge,
            .command(String(localized: "Edit Permissions…"), #selector(reader.editPermissions(_:)))
        ]
    }

    #if os(macOS)
    private static var _reduce: [MenuNode] {
        [.command(String(localized: "Reduce File Size…"), #selector(ReaderController.reduceFileSize(_:)))]
    }

    private static var _word: [MenuNode] {
        [.command(String(localized: "Word Document…"), #selector(ReaderController.exportTo(_:)), tag: ExportFormat.word.tag)]
    }
    #else
    private static let _reduce: [MenuNode] = []
    private static let _word: [MenuNode] = []
    #endif

    static var merge: MenuNode {
        .command(String(localized: "Merge Files…"), #selector(AppTarget.mergeFiles(_:)))
    }

    static var print: MenuNode {
        .command(String(localized: "Print…"), #selector(ReaderController.printDocument(_:)), key: "p")
    }
}

extension ReaderController {
    var _actions: ExportActions {
        ExportActions(editor: model.editor, name: model.fileName, presenter: model.editor?.presenter)
    }

    @objc func saveFlattened(_ sender: Any?) {
        _actions.saveFlattened()
    }

    #if os(macOS)
    @objc func reduceFileSize(_ sender: Any?) {
        Task { await _actions.reduceFileSize() }
    }
    #endif

    @objc func exportTo(_ sender: Any?) {
        _actions.export(ExportFormat(tag: MenuSender.tag(of: sender)))
    }

    @objc func exportImage(_ sender: Any?) {
        _actions.export(.lastImage)
    }

    @objc func exportSummary(_ sender: Any?) {
        _actions.exportSummary(AnnotationSummary.Format(tag: MenuSender.tag(of: sender)))
    }

    @objc func editPermissions(_ sender: Any?) {
        Task { await _actions.editPermissions() }
    }

    #if os(macOS)
    @objc func printDocument(_ sender: Any?) {
        _actions.print()
    }
    #endif
}

extension AppTarget {
    @objc func mergeFiles(_ sender: Any?) {
        ExportActions(editor: nil, name: "", presenter: presenter).mergeFiles()
    }
}
