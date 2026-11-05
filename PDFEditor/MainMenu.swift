#if os(macOS)
import AppKit
#else
import UIKit
#endif

@MainActor
enum MainMenu {
    private static var _trees: [(title: String, nodes: [MenuNode])] {
        [
            (String(localized: "File"), _file),
            (String(localized: "Edit"), _edit),
            (String(localized: "View"), _view),
            (String(localized: "Go"), GoCommands.nodes),
            (String(localized: "Tools"), _tools)
        ]
    }

    static var bar: [MenuNode] {
        _trees.map { .submenu($0.title, $0.nodes) }
    }

    static var settings: MenuNode {
        .command(String(localized: "Settings…"), #selector(PDFEditorApp.showSettings(_:)), key: ",")
    }

    static var save: Selector {
        _Standard.save
    }

    private static var _file: [MenuNode] {
        [.command(String(localized: "New"), _Standard.new, key: "n")]
            + ScanCommands.nodes
            + [
                .command(String(localized: "Open…"), _Standard.open, key: "o"),
                .divider,
                .command(String(localized: "Close"), _Standard.close, key: "w"),
                .command(String(localized: "Save"), _Standard.save, key: "s"),
                .command(String(localized: "Save As…"), _Standard.saveAs, key: MenuKey("s", [.command, .shift])),
                .command(String(localized: "Revert to Saved"), _Standard.revert),
                .divider,
                _Standard.share
            ]
            + ExportCommands.nodes
            + [.divider, ExportCommands.print]
    }

    private static var _edit: [MenuNode] {
        [
            .command(String(localized: "Undo"), Selector(("undo:")), key: "z"),
            .command(String(localized: "Redo"), Selector(("redo:")), key: MenuKey("z", [.command, .shift])),
            .divider,
            .command(String(localized: "Cut"), _Standard.cut, key: "x"),
            .command(String(localized: "Copy"), _Standard.copy, key: "c"),
            .command(String(localized: "Paste"), _Standard.paste, key: "v"),
            .command(String(localized: "Delete"), _Standard.delete),
            .command(String(localized: "Select All"), _Standard.selectAll, key: "a")
        ]
            + EditCommands.nodes
            + [
                .divider,
                .command(String(localized: "Insert Blank Page"), #selector(ReaderController.insertBlankPage(_:))),
                .command(String(localized: "Rotate Current Page Left"), #selector(ReaderController.rotatePageLeft(_:)), key: "l"),
                .command(String(localized: "Rotate Current Page Right"), #selector(ReaderController.rotatePageRight(_:)), key: "r")
            ]
            + AnnotationCommands.nodes
            + [
                .divider,
                .submenu(String(localized: "Find"), validate: #selector(ReaderController.showFind(_:)), FindCommands.nodes)
            ]
    }

    private static var _view: [MenuNode] {
        let reader = ReaderController.self
        return ViewCommands.nodes
            + [
                .divider,
                ToolbarEntry.zoomIn.command(key: "="),
                ToolbarEntry.zoomOut.command(key: "-"),
                ToolbarEntry.actualSize.command(key: "0"),
                ViewCommands.physicalSize,
                .command(String(localized: "Fit Width"), #selector(reader.fitWidth(_:)), key: "9"),
                .command(String(localized: "Fit Page"), #selector(reader.fitPage(_:)), key: "8"),
                ViewCommands.zoomToSelection,
                .divider
            ]
            + EditorMode.allCases.map { .command($0.title, #selector(reader.chooseMode(_:)), tag: $0.tag) }
            + [
                .command(String(localized: "Hide Tools"), #selector(reader.hideTools(_:))),
                .divider,
                .command(
                    String(localized: "Show Inspector"),
                    #selector(reader.toggleInspectorShown(_:)),
                    key: MenuKey("i", [.command, .control]),
                    symbol: "info.circle"
                ),
                .divider,
                ViewCommands.theme
            ]
    }

    private static var _tools: [MenuNode] {
        ViewCommands.tools
            + EditorMode.allCases.map { .submenu($0.title, validate: $0.action, $0.nodes) }
            + [
                .divider,
                AnnotateMenu.arrange,
                .divider
            ]
            + BookmarkCommands.nodes
    }
}

#if os(macOS)
extension MainMenu {
    static func make() -> NSMenu {
        let name = PDFEditorApp.name
        let services = NSMenu(title: String(localized: "Services"))
        let window = NSMenu(title: String(localized: "Window"), nodes: [
            .command(String(localized: "Minimize"), #selector(NSWindow.performMiniaturize(_:)), key: "m"),
            .command(String(localized: "Zoom"), #selector(NSWindow.performZoom(_:))),
            .divider,
            .command(String(localized: "Bring All to Front"), #selector(NSApplication.arrangeInFront(_:)))
        ])
        let help = NSMenu(title: String(localized: "Help"), nodes: [
            .command(String(localized: "\(name) Help"), #selector(NSApplication.showHelp(_:)))
        ])
        let app: MenuNode = .submenu(name, [
            .command(String(localized: "About \(name)"), #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
            .divider,
            settings,
            .divider,
            .system(_item(services)),
            .divider,
            .command(String(localized: "Hide \(name)"), #selector(NSApplication.hide(_:)), key: "h"),
            .command(
                String(localized: "Hide Others"),
                #selector(NSApplication.hideOtherApplications(_:)),
                key: MenuKey("h", [.command, .option])
            ),
            .command(String(localized: "Show All"), #selector(NSApplication.unhideAllApplications(_:))),
            .divider,
            .command(String(localized: "Quit \(name)"), #selector(NSApplication.terminate(_:)), key: "q")
        ])
        let menu = NSMenu(nodes: [app] + bar + [.system(_item(window)), .system(_item(help))])
        NSApp.servicesMenu = services
        NSApp.windowsMenu = window
        NSApp.helpMenu = help
        return menu
    }

    private static func _item(_ menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }
}
#else
extension MainMenu {
    static var more: [MenuNode] {
        bar + [.divider, settings]
    }

    static var browser: [MenuNode] {
        ScanCommands.nodes + [ExportCommands.merge, .divider, settings]
    }

    static func build(_ builder: any UIMenuBuilder) {
        guard builder.system == .main else { return }
        let app = UIMenu(options: .displayInline, children: UIMenu.elements([settings], main: true))
        if builder.menu(for: .preferences) != nil {
            builder.replace(menu: .preferences, with: app)
        } else {
            builder.insertSibling(app, afterMenu: .about)
        }
        builder.remove(menu: .format)
        let ids: [UIMenu.Identifier] = [.file, .edit, .view, _id("go"), _id("tools")]
        for (index, tree) in _trees.enumerated() {
            let menu = UIMenu(title: tree.title, identifier: ids[index], children: UIMenu.elements(tree.nodes, main: true))
            if builder.menu(for: ids[index]) != nil {
                builder.replace(menu: ids[index], with: menu)
            } else {
                builder.insertSibling(menu, afterMenu: index > 0 ? ids[index - 1] : .application)
            }
        }
    }

    private static func _id(_ name: String) -> UIMenu.Identifier {
        UIMenu.Identifier("\(Bundle.main.bundleIdentifier ?? "PDFEditor").\(name)")
    }
}
#endif

private enum _Standard {
    #if os(macOS)
    static var new: Selector { #selector(NSDocumentController.newDocument(_:)) }
    static var open: Selector { #selector(NSDocumentController.openDocument(_:)) }
    static var close: Selector { #selector(NSWindow.performClose(_:)) }
    static var save: Selector { #selector(NSDocument.save(_:)) }
    static var saveAs: Selector { #selector(NSDocument.saveAs(_:)) }
    static var revert: Selector { #selector(NSDocument.revertToSaved(_:)) }
    static var cut: Selector { #selector(NSText.cut(_:)) }
    static var copy: Selector { #selector(NSText.copy(_:)) }
    static var paste: Selector { #selector(NSText.paste(_:)) }
    static var delete: Selector { #selector(NSText.delete(_:)) }
    static var selectAll: Selector { #selector(NSText.selectAll(_:)) }

    @MainActor
    static var share: MenuNode {
        .system(NSDocumentController.shared.standardShareMenuItem())
    }
    #else
    static var new: Selector { #selector(PDFEditorApp.newDocument(_:)) }
    static var open: Selector { #selector(PDFEditorApp.openDocument(_:)) }
    static var close: Selector { #selector(ReaderController.performClose(_:)) }
    static var save: Selector { #selector(ReaderController.saveDocument(_:)) }
    static var saveAs: Selector { #selector(ReaderController.saveDocumentAs(_:)) }
    static var revert: Selector { #selector(ReaderController.revertDocumentToSaved(_:)) }
    static var cut: Selector { #selector(UIResponderStandardEditActions.cut(_:)) }
    static var copy: Selector { #selector(UIResponderStandardEditActions.copy(_:)) }
    static var paste: Selector { #selector(UIResponderStandardEditActions.paste(_:)) }
    static var delete: Selector { #selector(UIResponderStandardEditActions.delete(_:)) }
    static var selectAll: Selector { #selector(UIResponderStandardEditActions.selectAll(_:)) }

    static var share: MenuNode {
        .command(String(localized: "Share…"), #selector(ReaderController.shareDocument(_:)))
    }
    #endif
}

private extension EditorMode {
    var action: Selector {
        switch self {
        case .annotate: #selector(ReaderController.annotate(_:))
        case .edit: #selector(ReaderController.editTool(_:))
        case .forms: #selector(ReaderController.formsTool(_:))
        case .scan: #selector(ReaderController.scanTool(_:))
        case .measure: #selector(ReaderController.measureTool(_:))
        case .pages: #selector(ReaderController.pagesTool(_:))
        }
    }

    @MainActor
    var nodes: [MenuNode] {
        switch self {
        case .annotate: AnnotateMenu.nodes
        case .edit: EditMenu.nodes
        case .forms: FormsMenu.nodes
        case .scan: ScanMenu.nodes
        case .measure: MeasureMenu.nodes
        case .pages: PagesMenu.nodes
        }
    }
}
