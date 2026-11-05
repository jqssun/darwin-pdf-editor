#if os(iOS)
import UIKit

class KeyView: UIView {
    var onCommand: ((KeyCommand) -> Bool)?
    var accessory: UIView?
    private let keys = KeyPresses()

    override var canBecomeFirstResponder: Bool {
        true
    }

    override var inputAccessoryView: UIView? {
        accessory
    }

    func claim(_ key: KeyCommand) -> Bool {
        onCommand?(key) ?? false
    }

    func type(_ text: String) -> Bool {
        false
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        keys.began(presses) { key in
            if let command = KeyCommand(key) { return claim(command) }
            return key.modifierFlags.isDisjoint(with: [.control, .alternate, .command]) && !key.characters
                .isEmpty && type(key.characters)
        } forward: {
            super.pressesBegan($0, with: event)
        }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        keys.ended(presses) { super.pressesEnded($0, with: event) }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        keys.ended(presses) { super.pressesCancelled($0, with: event) }
    }
}

final class FocusRing: KeyView {
    private let ring = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        ring.layer.borderWidth = 3
        ring.layer.cornerRadius = 5
        addSubview(ring)
        _tint()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        ring.frame = bounds.insetBy(dx: -3, dy: -3)
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        _tint()
    }

    override func type(_ text: String) -> Bool {
        text == " " && claim(.press)
    }

    private func _tint() {
        ring.layer.borderColor = tintColor.withAlphaComponent(0.5).cgColor
    }
}

extension UIToolbar {
    static func fields(send: @escaping (KeyCommand) -> Void, done: @escaping () -> Void) -> UIToolbar {
        let bar = UIToolbar()
        bar.items = [
            UIBarButtonItem(primaryAction: UIAction(title: String(localized: "Previous"), image: UIImage(systemName: "chevron.up")) { _ in
                send(.backtab)
            }),
            UIBarButtonItem(primaryAction: UIAction(title: String(localized: "Next"), image: UIImage(systemName: "chevron.down")) { _ in
                send(.tab)
            }),
            .flexibleSpace(),
            UIBarButtonItem(systemItem: .done, primaryAction: UIAction { _ in done() })
        ]
        bar.sizeToFit()
        return bar
    }
}
#endif
