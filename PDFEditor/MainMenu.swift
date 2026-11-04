import AppKit

@MainActor
enum MainMenu {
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
        let bar = NSMenu(nodes: [
            .submenu(name, [
                .command(String(localized: "About \(name)"), #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
                .divider,
                .command(String(localized: "Settings…"), #selector(PDFEditorApp.showSettings(_:)), key: ","),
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
            ]),
            .submenu(String(localized: "File"), _file),
            .submenu(String(localized: "Edit"), _edit),
            .submenu(String(localized: "View"), _view),
            .submenu(String(localized: "Go"), GoCommands.nodes),
            .submenu(String(localized: "Tools"), _tools),
            .system(_item(window)),
            .system(_item(help))
        ])
        NSApp.servicesMenu = services
        NSApp.windowsMenu = window
        NSApp.helpMenu = help
        return bar
    }

    private static var _file: [MenuNode] {
        [.command(String(localized: "New"), #selector(NSDocumentController.newDocument(_:)), key: "n")]
            + ScanCommands.nodes
            + [
                .command(String(localized: "Open…"), #selector(NSDocumentController.openDocument(_:)), key: "o"),
                .divider,
                .command(String(localized: "Close"), #selector(NSWindow.performClose(_:)), key: "w"),
                .command(String(localized: "Save"), #selector(NSDocument.save(_:)), key: "s"),
                .command(String(localized: "Save As…"), #selector(NSDocument.saveAs(_:)), key: MenuKey("s", [.command, .shift])),
                .command(String(localized: "Revert to Saved"), #selector(NSDocument.revertToSaved(_:))),
                .divider,
                .system(NSDocumentController.shared.standardShareMenuItem())
            ]
            + ExportCommands.nodes
            + [.divider, ExportCommands.print]
    }

    private static var _edit: [MenuNode] {
        [
            .command(String(localized: "Undo"), Selector(("undo:")), key: "z"),
            .command(String(localized: "Redo"), Selector(("redo:")), key: MenuKey("z", [.command, .shift])),
            .divider,
            .command(String(localized: "Cut"), #selector(NSText.cut(_:)), key: "x"),
            .command(String(localized: "Copy"), #selector(NSText.copy(_:)), key: "c"),
            .command(String(localized: "Paste"), #selector(NSText.paste(_:)), key: "v"),
            .command(String(localized: "Delete"), #selector(NSText.delete(_:))),
            .command(String(localized: "Select All"), #selector(NSText.selectAll(_:)), key: "a")
        ]
            + EditCommands.nodes
            + [
                .divider,
                .command(String(localized: "Insert Blank Page"), #selector(ReaderWindowController.insertBlankPage(_:))),
                .command(String(localized: "Rotate Current Page Left"), #selector(ReaderWindowController.rotatePageLeft(_:)), key: "l"),
                .command(String(localized: "Rotate Current Page Right"), #selector(ReaderWindowController.rotatePageRight(_:)), key: "r")
            ]
            + AnnotationCommands.nodes
            + [
                .divider,
                .submenu(String(localized: "Find"), validate: #selector(ReaderWindowController.showFind(_:)), FindCommands.nodes)
            ]
    }

    private static var _view: [MenuNode] {
        let reader = ReaderWindowController.self
        return ViewCommands.nodes
            + [
                .divider,
                .command(String(localized: "Zoom In"), #selector(reader.zoomIn(_:)), key: "=", symbol: "plus.magnifyingglass"),
                .command(String(localized: "Zoom Out"), #selector(reader.zoomOut(_:)), key: "-", symbol: "minus.magnifyingglass"),
                .command(String(localized: "Actual Size"), #selector(reader.zoomToActualSize(_:)), key: "0", symbol: "1.magnifyingglass"),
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

    private static func _item(_ menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }
}

private extension EditorMode {
    var action: Selector {
        switch self {
        case .annotate: #selector(ReaderWindowController.annotate(_:))
        case .edit: #selector(ReaderWindowController.editTool(_:))
        case .forms: #selector(ReaderWindowController.formsTool(_:))
        case .scan: #selector(ReaderWindowController.scanTool(_:))
        case .measure: #selector(ReaderWindowController.measureTool(_:))
        case .pages: #selector(ReaderWindowController.pagesTool(_:))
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
