#if os(iOS)
import UIKit

extension UIMenu {
    convenience init(title: String = "", nodes: [MenuNode], from owner: UIResponder) {
        self.init(title: title, children: Self._elements(nodes, from: owner.firstResponder, main: false, enabled: true))
    }

    static func elements(_ nodes: [MenuNode], main: Bool) -> [UIMenuElement] {
        _elements(nodes, from: nil, main: main, enabled: true)
    }

    static func deferred(from owner: UIResponder?, _ build: @escaping @MainActor (UIResponder?) -> [MenuNode]) -> UIDeferredMenuElement {
        .uncached { [weak owner] done in
            done(MainActor.assumeIsolated {
                let start = owner?.firstResponder ?? UIResponder.focused
                return _elements(build(start), from: start, main: false, enabled: true)
            })
        }
    }

    private static func _elements(_ nodes: [MenuNode], from start: UIResponder?, main: Bool, enabled: Bool) -> [UIMenuElement] {
        let groups = nodes.split { if case .divider = $0 { true } else { false } }.map {
            $0.compactMap { _element($0, from: start, main: main, enabled: enabled) }
        }
        guard groups.count > 1 else { return groups.first ?? [] }
        return groups.map { UIMenu(options: .displayInline, children: $0) }
    }

    private static func _element(_ node: MenuNode, from start: UIResponder?, main: Bool, enabled: Bool) -> UIMenuElement? {
        switch node {
        case let .action(title, allowed, checked, run):
            return UIAction(title: title, attributes: allowed && enabled ? [] : .disabled, state: checked ? .on : .off) { _ in run() }
        case let .command(title, action, key, tag, symbol):
            let image = symbol.flatMap { UIImage(systemName: $0) }
            if main {
                guard let key, !key.key.isEmpty else { return UICommand(title: title, image: image, action: action, propertyList: tag) }
                let command = UIKeyCommand(
                    title: title,
                    image: image,
                    action: action,
                    input: key.key,
                    modifierFlags: key.modifiers.flags,
                    propertyList: tag
                )
                command.wantsPriorityOverSystemBehavior = key.navigates
                return command
            }
            let command = UICommand(title: title, image: image, action: action, propertyList: tag)
            let target = start?.resolve(command)
            guard !command.attributes.contains(.hidden) else { return nil }
            let allowed = target != nil && enabled && !command.attributes.contains(.disabled)
            return UIAction(title: command.title, image: image, attributes: allowed ? [] : .disabled, state: command.state) { _ in
                command.send(to: target)
            }
        case let .submenu(title, validate, allowed, children):
            let valid = main || validate.map { start?.target(forAction: $0, withSender: UICommand(action: $0)) != nil } ?? true
            return UIMenu(title: title, children: _elements(children, from: start, main: main, enabled: allowed && enabled && valid))
        case let .feed(title, build):
            return UIMenu(title: title, children: [deferred(from: start, build)])
        case let .section(title, children):
            let elements = _elements(children, from: start, main: main, enabled: enabled)
            return elements.isEmpty ? nil : UIMenu(title: title, options: .displayInline, children: elements)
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
        let items = MenuNode.flat(nodes, from: view.firstResponder) { show($0, in: view, rect: rect) }.map { _item($0.title, $0.run) }
        _install(on: type(of: view))
        UIMenuController.shared.menuItems = items
        UIMenuController.shared.showMenu(from: view, rect: rect)
    }

    static func handles(_ action: Selector) -> Bool {
        _index(action).map { $0 < runs.count } ?? false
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

extension MenuNode {
    @MainActor
    static func flat(
        _ nodes: [MenuNode],
        from start: UIResponder?,
        open: @escaping @MainActor ([MenuNode]) -> Void
    ) -> [(title: String, run: () -> Void)] {
        nodes.flatMap { node -> [(title: String, run: () -> Void)] in
            switch node {
            case let .action(title, enabled, _, run):
                return enabled ? [(title, run)] : []
            case let .command(title, action, _, tag, _):
                let command = UICommand(title: title, action: action, propertyList: tag)
                guard let target = start?.resolve(command), !command.attributes.contains(.hidden) else { return [] }
                return [(command.title, { command.send(to: target) })]
            case let .submenu(title, _, enabled, children):
                return enabled ? [(title + "\u{2026}", { open(children) })] : []
            case let .feed(title, build):
                return [(title + "\u{2026}", { open(build(start)) })]
            case let .section(_, children):
                return flat(children, from: start, open: open)
            case .divider:
                return []
            }
        }
    }
}

extension UIViewController {
    func showSheet(_ nodes: [MenuNode], from item: UIBarButtonItem) {
        let sheet = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
        for entry in MenuNode.flat(nodes, from: firstResponder, open: { [weak self] in self?.showSheet($0, from: item) }) {
            sheet.addAction(UIAlertAction(title: entry.title, style: .default) { _ in entry.run() })
        }
        sheet.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        sheet.popoverPresentationController?.barButtonItem = item
        top.presentAfterTransition(sheet)
    }
}

extension UIBarButtonItem {
    static func menu(
        _ title: String,
        symbol: String,
        from owner: UIResponder,
        build: @escaping @MainActor () -> [MenuNode]
    ) -> UIBarButtonItem {
        UIBarButtonItem(
            title: title,
            image: UIImage(systemName: symbol),
            primaryAction: nil,
            menu: UIMenu(children: [UIMenu.deferred(from: owner) { _ in build() }])
        )
    }

    static func more(from owner: UIResponder, _ build: @escaping @MainActor () -> [MenuNode]) -> UIBarButtonItem {
        menu(String(localized: "More"), symbol: "ellipsis.circle", from: owner, build: build)
    }
}

extension UICommand {
    func apply(_ state: MenuState) {
        if let checked = state.checked { self.state = checked ? .on : .off }
        if let title = state.title { self.title = title }
        guard state.hidden == true else { return }
        attributes.insert(.hidden)
        if #unavailable(iOS 16) { attributes.insert(.disabled) }
    }

    func send(to target: UIResponder?) {
        UIApplication.shared.sendAction(action, to: target, from: self, for: nil)
    }
}

extension UIResponder {
    private static weak var _first: UIResponder?

    static var focused: UIResponder? {
        _first = nil
        UIApplication.shared.sendAction(#selector(_claim(_:)), to: nil, from: nil, for: nil)
        return _first
    }

    var firstResponder: UIResponder {
        guard let focused = Self.focused, let window = _window, focused._window === window else { return self }
        return focused
    }

    private var _window: UIWindow? {
        sequence(first: self, next: \.next).lazy.compactMap { $0 as? UIWindow }.first
    }

    func resolve(_ command: UICommand) -> UIResponder? {
        let target = target(forAction: command.action, withSender: command) as? UIResponder
        target?.validate(command)
        return target
    }

    @objc private func _claim(_ sender: Any?) {
        UIResponder._first = self
    }
}

extension MenuKey.Special {
    var input: String {
        switch self {
        case .pageUp: UIKeyCommand.inputPageUp
        case .pageDown: UIKeyCommand.inputPageDown
        case .upArrow: UIKeyCommand.inputUpArrow
        case .downArrow: UIKeyCommand.inputDownArrow
        }
    }
}

private extension MenuKey {
    var navigates: Bool {
        Special.allCases.contains { $0.input == key }
    }
}
#endif
