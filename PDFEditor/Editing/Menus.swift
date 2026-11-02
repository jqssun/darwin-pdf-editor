import AppKit
import SwiftUI

final class ActionItem: NSMenuItem {
    private let run: () -> Void

    init(_ title: String, image: NSImage? = nil, checked: Bool = false, enabled: Bool = true, run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(_fire), keyEquivalent: "")
        target = self
        self.image = image
        state = checked ? .on : .off
        isEnabled = enabled
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError()
    }

    @objc private func _fire() {
        run()
    }
}

/// one item list for context menus and menu bar
enum MenuNode {
    case action(String, enabled: Bool = true, run: () -> Void)
    case submenu(String, enabled: Bool = true, [MenuNode])
    case divider
}

extension NSMenu {
    convenience init(title: String = "", nodes: [MenuNode]) {
        self.init(title: title)
        autoenablesItems = false
        for node in nodes {
            switch node {
            case let .action(title, enabled, run):
                addItem(ActionItem(title, enabled: enabled, run: run))
            case let .submenu(title, enabled, children):
                let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                item.submenu = NSMenu(title: title, nodes: children)
                item.isEnabled = enabled
                addItem(item)
            case .divider:
                addItem(.separator())
            }
        }
    }
}

struct MenuNodes: View {
    let nodes: [MenuNode]

    var body: some View {
        ForEach(nodes.indices, id: \.self) { index in
            switch nodes[index] {
            case let .action(title, enabled, run):
                Button(title, action: run).disabled(!enabled)
            case let .submenu(title, enabled, children):
                Menu(title) { MenuNodes(nodes: children) }.disabled(!enabled)
            case .divider:
                Divider()
            }
        }
    }
}
