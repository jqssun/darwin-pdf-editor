import Foundation
#if os(macOS)
import AppKit
#endif

@MainActor
enum GoCommands {
    static var nodes: [MenuNode] {
        let reader = ReaderController.self
        return [
            .command(String(localized: "Up"), #selector(reader.goUp(_:)), key: MenuKey.special(.pageUp), symbol: "arrow.up"),
            .command(String(localized: "Down"), #selector(reader.goDown(_:)), key: MenuKey.special(.pageDown), symbol: "arrow.down"),
            .command(
                String(localized: "Previous Item"),
                #selector(reader.previousItem(_:)),
                key: MenuKey.special(.upArrow, .option),
                symbol: "arrow.up.document"
            ),
            .command(
                String(localized: "Next Item"),
                #selector(reader.nextItem(_:)),
                key: MenuKey.special(.downArrow, .option),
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
}

@MainActor
enum ViewCommands {
    static var nodes: [MenuNode] {
        let reader = ReaderController.self
        let mask: KeyModifiers = [.command, .option]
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

extension ReaderController {
    @objc func toggleHideSidebar(_ sender: Any?) {
        isSidebarShown.toggle()
    }

    @objc func sidebarMode(_ sender: Any?) {
        model.sidebarTab = SidebarTab(tag: MenuSender.tag(of: sender))
        if !isSidebarShown { isSidebarShown = true }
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
        guard let doc = model.editor?.doc else { return }
        askPage(model.pageName, numeric: doc.pageLabels.isEmpty) { [weak self] text in
            guard let model = self?.model else { return }
            if let page = model.page(named: text) { model.go(to: page) } else { Platform.beep() }
        }
    }

    @objc func goBack(_ sender: Any?) {
        model.goBack()
    }

    @objc func goForward(_ sender: Any?) {
        model.goForward()
    }

    func navigationState(for action: Selector, tag: Int) -> MenuState? {
        switch action {
        case #selector(toggleHideSidebar(_:)):
            MenuState(checked: !isSidebarShown)
        case #selector(sidebarMode(_:)):
            MenuState(checked: isSidebarShown && model.sidebarTab.tag == tag)
        case #selector(goUp(_:)):
            MenuState(enabled: content.document?.canScrollScreen(-1) == true)
        case #selector(goDown(_:)):
            MenuState(enabled: content.document?.canScrollScreen(1) == true)
        case #selector(previousItem(_:)):
            MenuState(enabled: model.page(stepping: -1) != nil)
        case #selector(nextItem(_:)):
            MenuState(enabled: model.page(stepping: 1) != nil)
        case #selector(goToPage(_:)):
            MenuState(enabled: model.pageCount > 1)
        case #selector(goBack(_:)):
            MenuState(enabled: model.canGoBack)
        case #selector(goForward(_:)):
            MenuState(enabled: model.canGoForward)
        default:
            nil
        }
    }

    private func _step(_ step: Int) {
        if let page = model.page(stepping: step) { model.go(to: page) }
    }
}
