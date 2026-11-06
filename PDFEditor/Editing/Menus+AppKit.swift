#if os(macOS)
import AppKit

final class ActionItem: NSMenuItem, NSMenuItemValidation {
    private let run: () -> Void
    private let allowed: Bool

    init(_ title: String, image: NSImage? = nil, checked: Bool = false, enabled: Bool = true, run: @escaping () -> Void) {
        self.run = run
        allowed = enabled
        super.init(title: title, action: #selector(_fire), keyEquivalent: "")
        target = self
        self.image = image
        state = checked ? .on : .off
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError()
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        allowed
    }

    @objc private func _fire() {
        run()
    }
}

private final class FeedItem: NSMenuItem, NSMenuDelegate, NSMenuItemValidation {
    private let build: @MainActor () -> [MenuNode]

    init(_ title: String, build: @escaping @MainActor () -> [MenuNode]) {
        self.build = build
        super.init(title: title, action: #selector(_open), keyEquivalent: "")
        target = self
        submenu = NSMenu(title: title)
        submenu?.delegate = self
        NotificationCenter.default.addObserver(self, selector: #selector(_drop), name: NSWindow.willCloseNotification, object: nil)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError()
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        !build().isEmpty
    }

    @objc private func _open() {}

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.add(build())
    }

    func menuHasKeyEquivalent(
        _ menu: NSMenu,
        for event: NSEvent,
        target: AutoreleasingUnsafeMutablePointer<AnyObject?>,
        action: UnsafeMutablePointer<Selector?>
    ) -> Bool {
        false
    }

    @objc private func _drop() {
        submenu?.removeAllItems()
    }
}

extension NSMenu {
    convenience init(title: String = "", nodes: [MenuNode]) {
        self.init(title: title)
        add(nodes)
    }

    func add(_ nodes: [MenuNode]) {
        nodes.map(Self._item).forEach(addItem)
    }

    private static func _item(_ node: MenuNode) -> NSMenuItem {
        switch node {
        case let .action(title, enabled, checked, run):
            return ActionItem(title, checked: checked, enabled: enabled, run: run)
        case let .command(title, action, key, tag, symbol):
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key?.key ?? "")
            item.keyEquivalentModifierMask = key?.modifiers.flags ?? []
            item.tag = tag
            item.image = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
            return item
        case let .submenu(title, validation, enabled, children):
            let item = enabled ? NSMenuItem() : ActionItem(title, enabled: false) {}
            item.title = title
            if let validation { item.action = validation }
            item.submenu = NSMenu(title: title, nodes: children)
            return item
        case let .feed(title, build):
            return FeedItem(title) { build(NSApp.mainWindow?.windowController) }
        case let .system(item):
            return item
        case .divider:
            return .separator()
        }
    }
}

extension MenuKey.Special {
    var input: String {
        let code = switch self {
        case .pageUp: NSPageUpFunctionKey
        case .pageDown: NSPageDownFunctionKey
        case .upArrow: NSUpArrowFunctionKey
        case .downArrow: NSDownArrowFunctionKey
        }
        return UnicodeScalar(code).map { String($0) } ?? ""
    }
}

extension NSMenuItem {
    func apply(_ state: MenuState) -> Bool {
        if let checked = state.checked { self.state = checked ? .on : .off }
        if let title = state.title { self.title = title }
        if let hidden = state.hidden { isHidden = hidden }
        return state.enabled
    }
}
#endif
