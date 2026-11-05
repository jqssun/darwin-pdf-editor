import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

struct MenuKey: ExpressibleByStringLiteral {
    let key: String
    let modifiers: KeyModifiers

    init(_ key: String, _ modifiers: KeyModifiers = .command) {
        self.key = key
        self.modifiers = modifiers
    }

    init(stringLiteral key: String) {
        self.init(key)
    }

    enum Special {
        case pageUp
        case pageDown
        case upArrow
        case downArrow
    }

    static func special(_ key: Special, _ modifiers: KeyModifiers = []) -> MenuKey {
        #if os(macOS)
        let code = switch key {
        case .pageUp: NSPageUpFunctionKey
        case .pageDown: NSPageDownFunctionKey
        case .upArrow: NSUpArrowFunctionKey
        case .downArrow: NSDownArrowFunctionKey
        }
        return MenuKey(UnicodeScalar(code).map { String($0) } ?? "", modifiers)
        #else
        let input = switch key {
        case .pageUp: UIKeyCommand.inputPageUp
        case .pageDown: UIKeyCommand.inputPageDown
        case .upArrow: UIKeyCommand.inputUpArrow
        case .downArrow: UIKeyCommand.inputDownArrow
        }
        return MenuKey(input, modifiers)
        #endif
    }
}

enum MenuNode {
    case action(String, enabled: Bool = true, checked: Bool = false, run: () -> Void)
    case command(String, Selector, key: MenuKey? = nil, tag: Int = 0, symbol: String? = nil)
    case submenu(String, validate: Selector? = nil, enabled: Bool = true, [MenuNode])
    case feed(String, @MainActor () -> [MenuNode])
    #if os(macOS)
    case system(NSMenuItem)
    #endif
    case divider
}

extension MenuNode {
    var plain: MenuNode {
        guard case let .command(title, action, _, tag, _) = self else { return self }
        return .command(title, action, tag: tag)
    }
}

extension MenuSender {
    @MainActor
    static func tag(of sender: Any?) -> Int {
        if let sender = sender as? MenuSender { return sender.tag }
        #if os(macOS)
        return (sender as? NSMenuItem)?.tag ?? 0
        #else
        return (sender as? UICommand)?.propertyList as? Int ?? 0
        #endif
    }

    @MainActor
    static func send(_ action: Selector, tag: Int) {
        #if os(macOS)
        NSApp.sendAction(action, to: nil, from: MenuSender(tag: tag))
        #else
        UIApplication.shared.sendAction(action, to: nil, from: MenuSender(tag: tag), for: nil)
        #endif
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
            case let .action(title, enabled, checked, run):
                if checked {
                    Toggle(title, isOn: Binding(get: { true }, set: { _ in run() })).disabled(!enabled)
                } else {
                    Button(title, action: run).disabled(!enabled)
                }
            case let .command(title, action, _, tag, symbol):
                Button {
                    MenuSender.send(action, tag: tag)
                } label: {
                    if let symbol { Label(title, systemImage: symbol) } else { Text(title) }
                }
            case let .submenu(title, _, enabled, children):
                Menu(title) { MenuNodes(nodes: children) }.disabled(!enabled)
            case let .feed(title, build):
                Menu(title) { MenuNodes(nodes: build()) }
            #if os(macOS)
            case .system:
                EmptyView()
            #endif
            case .divider:
                Divider()
            }
        }
    }
}
