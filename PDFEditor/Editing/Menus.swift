import AppKit
import SwiftUI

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

struct MenuKey: ExpressibleByStringLiteral {
    let key: String
    let modifiers: NSEvent.ModifierFlags

    init(_ key: String, _ modifiers: NSEvent.ModifierFlags = .command) {
        self.key = key
        self.modifiers = modifiers
    }

    init(stringLiteral key: String) {
        self.init(key)
    }
}

enum MenuNode {
    case action(String, enabled: Bool = true, run: () -> Void)
    case command(String, Selector, key: MenuKey? = nil, tag: Int = 0, symbol: String? = nil)
    case submenu(String, validate: Selector? = nil, enabled: Bool = true, [MenuNode])
    case feed(String, @MainActor () -> [MenuNode])
    case system(NSMenuItem)
    case divider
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
        case let .action(title, enabled, run):
            return ActionItem(title, enabled: enabled, run: run)
        case let .command(title, action, key, tag, symbol):
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key?.key ?? "")
            item.keyEquivalentModifierMask = key?.modifiers ?? []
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
            return FeedItem(title, build: build)
        case let .system(item):
            return item
        case .divider:
            return .separator()
        }
    }
}

extension CaseIterable where Self: Equatable, AllCases == [Self] {
    var tag: Int {
        Self.allCases.firstIndex(of: self) ?? 0
    }

    init(tag: Int) {
        self = Self.allCases[tag]
    }
}

struct MenuNodes: View {
    let nodes: [MenuNode]

    var body: some View {
        ForEach(nodes.indices, id: \.self) { index in
            switch nodes[index] {
            case let .action(title, enabled, run):
                Button(title, action: run).disabled(!enabled)
            case let .command(title, action, _, tag, symbol):
                Button {
                    let sender = NSMenuItem()
                    sender.tag = tag
                    NSApp.sendAction(action, to: nil, from: sender)
                } label: {
                    if let symbol { Label(title, systemImage: symbol) } else { Text(title) }
                }
            case let .submenu(title, _, enabled, children):
                Menu(title) { MenuNodes(nodes: children) }.disabled(!enabled)
            case let .feed(title, build):
                Menu(title) { MenuNodes(nodes: build()) }
            case .system:
                EmptyView()
            case .divider:
                Divider()
            }
        }
    }
}
