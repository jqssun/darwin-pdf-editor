import AppKit

@MainActor
enum GoCommands {
    static var nodes: [MenuNode] {
        let reader = ReaderWindowController.self
        return [
            .command(String(localized: "Up"), #selector(reader.goUp(_:)), key: _key(NSPageUpFunctionKey), symbol: "arrow.up"),
            .command(String(localized: "Down"), #selector(reader.goDown(_:)), key: _key(NSPageDownFunctionKey), symbol: "arrow.down"),
            .command(
                String(localized: "Previous Item"),
                #selector(reader.previousItem(_:)),
                key: _key(NSUpArrowFunctionKey, .option),
                symbol: "arrow.up.document"
            ),
            .command(
                String(localized: "Next Item"),
                #selector(reader.nextItem(_:)),
                key: _key(NSDownArrowFunctionKey, .option),
                symbol: "arrow.down.document"
            ),
            .command(
                String(localized: "Go to Page…"),
                #selector(reader.goToPage(_:)),
                key: MenuKey("g", [.command, .option]),
                symbol: "arrow.turn.down.right"
            ),
            .divider,
            .command(String(localized: "Back"), #selector(reader.goBack(_:)), key: "[", symbol: "arrow.backward"),
            .command(String(localized: "Forward"), #selector(reader.goForward(_:)), key: "]", symbol: "arrow.forward")
        ]
    }

    private static func _key(_ code: Int, _ modifiers: NSEvent.ModifierFlags = []) -> MenuKey {
        MenuKey(UnicodeScalar(code).map { String($0) } ?? "", modifiers)
    }
}

@MainActor
enum ViewCommands {
    static var nodes: [MenuNode] {
        let reader = ReaderWindowController.self
        let mask: NSEvent.ModifierFlags = [.command, .option]
        return [
            .command(
                String(localized: "Hide Sidebar"),
                #selector(reader.toggleHideSidebar(_:)),
                key: MenuKey("1", mask),
                symbol: "sidebar.left"
            )
        ]
            + SidebarTab.allCases.map {
                .command($0.title, #selector(reader.sidebarMode(_:)), key: MenuKey("\($0.tag + 2)", mask), tag: $0.tag, symbol: $0.symbol)
            }
            + [
                .command(
                    String(localized: "Contact Sheet"),
                    #selector(reader.toggleContactSheet(_:)),
                    key: MenuKey("6", mask),
                    symbol: "square.grid.3x3.square"
                ),
                .divider
            ]
            + PageDisplay.allCases.map {
                .command($0.title, #selector(reader.display(_:)), key: MenuKey("\($0.tag + 1)"), tag: $0.tag, symbol: $0.symbol)
            }
    }

    static var popup: [MenuNode] {
        nodes + popupExtras
    }

    static func item(_ id: NSToolbarItem.Identifier) -> NSToolbarItem {
        let label = String(localized: "View")
        let symbol = NSImage(systemSymbolName: "sidebar.leading", accessibilityDescription: nil)
        let title = NSMenuItem()
        title.image = symbol
        title.isHidden = true
        let menu = _plain(popup)
        menu.insertItem(title, at: 0)
        let button = NSPopUpButton(frame: .zero, pullsDown: true)
        button.bezelStyle = .toolbar
        button.imagePosition = .imageOnly
        (button.cell as? NSPopUpButtonCell)?.arrowPosition = .noArrow
        button.menu = menu
        button.setAccessibilityLabel(String(localized: "View Menu"))
        let form = NSMenuItem(title: label, action: nil, keyEquivalent: "")
        form.image = symbol
        form.submenu = _plain(popup)
        let item = NSToolbarItem(itemIdentifier: id)
        item.view = button
        item.label = label
        item.toolTip = String(localized: "Choose sidebar display")
        item.menuFormRepresentation = form
        return item
    }

    private static func _plain(_ nodes: [MenuNode]) -> NSMenu {
        let menu = NSMenu(nodes: nodes)
        for item in menu.items {
            item.keyEquivalent = ""
            item.image = nil
        }
        return menu
    }
}

private extension SidebarTab {
    var symbol: String {
        switch self {
        case .thumbnails: "sidebar.squares.leading"
        case .outline: "list.bullet.indent"
        case .annotations: "highlighter"
        case .bookmarks: "book"
        }
    }
}

private extension PageDisplay {
    var symbol: String {
        switch self {
        case .continuous: "scroll"
        case .single: "rectangle"
        case .twoPages: "rectangle.split.2x1"
        }
    }
}

extension ReaderWindowController {
    @objc func toggleHideSidebar(_ sender: Any?) {
        sidebar.animator().isCollapsed = !sidebar.isCollapsed
    }

    @objc func sidebarMode(_ sender: NSMenuItem) {
        model.sidebarTab = SidebarTab(tag: sender.tag)
        if sidebar.isCollapsed { sidebar.animator().isCollapsed = false }
    }

    @objc func goUp(_ sender: Any?) {
        content.document?.scrollScreen(-1)
    }

    @objc func goDown(_ sender: Any?) {
        content.document?.scrollScreen(1)
    }

    @objc func previousItem(_ sender: Any?) {
        _step(-1)
    }

    @objc func nextItem(_ sender: Any?) {
        _step(1)
    }

    @objc func goToPage(_ sender: Any?) {
        guard let window, let doc = model.editor?.doc else { return }
        PageNumberPanel(text: model.pageName, numeric: doc.pageLabels.isEmpty).begin(for: window) { [weak self] text in
            guard let model = self?.model else { return }
            if let page = model.page(named: text) { model.go(to: page) } else { NSSound.beep() }
        }
    }

    @objc func goBack(_ sender: Any?) {
        model.goBack()
    }

    @objc func goForward(_ sender: Any?) {
        model.goForward()
    }

    func validateNavigation(_ item: NSMenuItem) -> Bool? {
        switch item.action {
        case #selector(toggleHideSidebar(_:)):
            item.state = sidebar.isCollapsed ? .on : .off
        case #selector(sidebarMode(_:)):
            item.state = !sidebar.isCollapsed && model.sidebarTab.tag == item.tag ? .on : .off
        case #selector(goUp(_:)):
            return content.document?.canScrollScreen(-1) == true
        case #selector(goDown(_:)):
            return content.document?.canScrollScreen(1) == true
        case #selector(previousItem(_:)):
            return model.page(stepping: -1) != nil
        case #selector(nextItem(_:)):
            return model.page(stepping: 1) != nil
        case #selector(goToPage(_:)):
            return model.pageCount > 1
        case #selector(goBack(_:)):
            return model.canGoBack
        case #selector(goForward(_:)):
            return model.canGoForward
        default:
            return nil
        }
        return true
    }

    private func _step(_ step: Int) {
        if let page = model.page(stepping: step) { model.go(to: page) }
    }
}
