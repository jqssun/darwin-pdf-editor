#if os(iOS)
import UIKit

@MainActor
protocol MenuValidating: AnyObject {
    func menuState(for action: Selector, tag: Int) -> MenuState
}

extension UIMenu {
    convenience init(title: String = "", nodes: [MenuNode]) {
        self.init(title: title, children: Self.elements(nodes, main: false))
    }

    static func elements(_ nodes: [MenuNode], main: Bool, enabled: Bool = true) -> [UIMenuElement] {
        let groups = nodes.split { if case .divider = $0 { true } else { false } }.map {
            $0.compactMap { _element($0, main: main, enabled: enabled) }
        }
        guard groups.count > 1 else { return groups.first ?? [] }
        return groups.map { UIMenu(options: .displayInline, children: $0) }
    }

    static func deferred(_ build: @escaping @MainActor () -> [MenuNode]) -> UIDeferredMenuElement {
        .uncached { done in
            done(MainActor.assumeIsolated { elements(build(), main: false) })
        }
    }

    private static func _element(_ node: MenuNode, main: Bool, enabled: Bool) -> UIMenuElement? {
        switch node {
        case let .action(title, allowed, checked, run):
            return UIAction(title: title, attributes: allowed && enabled ? [] : .disabled, state: checked ? .on : .off) { _ in run() }
        case let .command(title, action, key, tag, symbol):
            let image = symbol.flatMap { UIImage(systemName: $0) }
            if main {
                guard let key, !key.key.isEmpty else { return UICommand(title: title, image: image, action: action, propertyList: tag) }
                return UIKeyCommand(title: title, image: image, action: action, input: key.key, modifierFlags: key.modifiers.flags, propertyList: tag)
            }
            let sender = MenuSender(tag: tag)
            let found = UIResponder.resolve(action, sender: sender)
            guard found.state.hidden != true else { return nil }
            let target = found.target
            return UIAction(
                title: found.state.title ?? title,
                image: image,
                attributes: target != nil && enabled ? [] : .disabled,
                state: found.state.checked == true ? .on : .off
            ) { _ in
                UIApplication.shared.sendAction(action, to: target, from: sender, for: nil)
            }
        case let .submenu(title, validate, allowed, children):
            let valid = main || validate.map { UIResponder.resolve($0, sender: nil).target != nil } ?? true
            return UIMenu(title: title, children: elements(children, main: main, enabled: allowed && enabled && valid))
        case let .feed(title, build):
            return UIMenu(title: title, children: [deferred(build)])
        case .divider:
            return nil
        }
    }
}

@MainActor
enum EditMenuItems {
    private static var runs: [() -> Void] = []
    private static var installed: [ObjectIdentifier: Int] = [:]

    static func show(_ nodes: [MenuNode], in view: UIView, rect: CGRect) {
        runs = []
        let items = _items(nodes, in: view, rect: rect)
        _install(on: type(of: view))
        UIMenuController.shared.menuItems = items
        UIMenuController.shared.showMenu(from: view, rect: rect)
    }

    static func handles(_ action: Selector) -> Bool {
        _index(action).map { $0 < runs.count } ?? false
    }

    private static func _items(_ nodes: [MenuNode], in view: UIView, rect: CGRect) -> [UIMenuItem] {
        nodes.compactMap { node in
            switch node {
            case let .action(title, enabled, _, run):
                enabled ? _item(title, run) : nil
            case let .command(title, action, _, tag, _):
                UIResponder.resolve(action, sender: MenuSender(tag: tag)).target.map { target in
                    _item(title) { UIApplication.shared.sendAction(action, to: target, from: MenuSender(tag: tag), for: nil) }
                }
            case let .submenu(title, _, enabled, children):
                enabled ? _item(title + "\u{2026}") { show(children, in: view, rect: rect) } : nil
            case let .feed(title, build):
                _item(title + "\u{2026}") { show(build(), in: view, rect: rect) }
            case .divider:
                nil
            }
        }
    }

    private static func _item(_ title: String, _ run: @escaping () -> Void) -> UIMenuItem {
        runs.append(run)
        return UIMenuItem(title: title, action: Selector("editMenuItem\(runs.count - 1):"))
    }

    private static func _install(on type: AnyClass) {
        let key = ObjectIdentifier(type)
        let have = installed[key, default: 0]
        guard runs.count > have else { return }
        for index in have ..< runs.count {
            let block: @convention(block) (AnyObject, AnyObject?) -> Void = { _, _ in
                MainActor.assumeIsolated {
                    guard index < runs.count else { return }
                    runs[index]()
                }
            }
            class_addMethod(type, Selector("editMenuItem\(index):"), imp_implementationWithBlock(block), "v@:@")
        }
        installed[key] = runs.count
    }

    private static func _index(_ action: Selector) -> Int? {
        let name = NSStringFromSelector(action)
        guard name.hasPrefix("editMenuItem"), name.hasSuffix(":") else { return nil }
        return Int(name.dropFirst("editMenuItem".count).dropLast())
    }
}

extension UIBarButtonItem {
    static func more(_ build: @escaping @MainActor () -> [MenuNode]) -> UIBarButtonItem {
        UIBarButtonItem(
            title: String(localized: "More"),
            image: UIImage(systemName: "ellipsis.circle"),
            primaryAction: nil,
            menu: UIMenu(children: [UIMenu.deferred(build)])
        )
    }
}

extension UICommand {
    func apply(_ state: MenuState) {
        if let checked = state.checked { self.state = checked ? .on : .off }
        if let title = state.title { self.title = title }
        guard state.hidden == true else { return }
        if #available(iOS 16, *) {
            attributes.insert(.hidden)
        } else {
            attributes.insert(.disabled)
        }
    }
}

extension UIResponder {
    private static weak var _first: UIResponder?

    static var focused: UIResponder? {
        _first = nil
        UIApplication.shared.sendAction(#selector(_claim(_:)), to: nil, from: nil, for: nil)
        return _first
    }

    static var firstResponder: UIResponder? {
        focused ?? UIViewController.top
    }

    static func resolve(_ action: Selector, sender: Any?) -> (target: UIResponder?, state: MenuState) {
        var next = firstResponder
        while let responder = next {
            if let validating = responder as? MenuValidating, responder.responds(to: action) {
                let state = validating.menuState(for: action, tag: MenuSender.tag(of: sender))
                return (state.enabled ? responder : nil, state)
            }
            if responder.canPerformAction(action, withSender: sender) { return (responder, MenuState()) }
            next = responder.next
        }
        return (nil, MenuState(enabled: false))
    }

    @objc private func _claim(_ sender: Any?) {
        UIResponder._first = self
    }
}
#endif
