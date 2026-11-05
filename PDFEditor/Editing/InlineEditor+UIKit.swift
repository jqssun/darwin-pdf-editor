#if os(iOS)
import UIKit

extension InlineEditor: UITextViewDelegate, UITextFieldDelegate {
    static func _control(_ style: Style, text: String, alignment: NSTextAlignment, look: Look) -> UIView {
        switch style {
        case .multiline, .rich:
            let view = _TextView()
            view.showsVerticalScrollIndicator = false
            view.backgroundColor = nil
            return view
        case let .combo(options):
            return _Combo(options, choice: text)
        case .line, .secure:
            let field = UITextField()
            field.text = text
            if case .secure = style { field.isSecureTextEntry = true }
            field.borderStyle = .none
            field.textAlignment = alignment
            field.textColor = look.color
            field.backgroundColor = look.background
            return field
        }
    }

    func _setUp(_ style: Style, text: String, font: UIFont, alignment: NSTextAlignment, look: Look) {
        box.undo = typingUndo
        box.onKey = { [weak self] key in
            guard let self else { return false }
            return command(key, multiline: textView != nil)
        }
        (control as? _Combo)?.onPick = { [weak self] row in self?.onPick?(row) }
        if let field = control as? UITextField {
            field.delegate = self
            field.addTarget(self, action: #selector(_edited), for: .editingChanged)
        }
        guard let textView else { return }
        if case .rich = style { textView.allowsEditingTextAttributes = true }
        textView.text = text
        textView.font = font
        textView.textAlignment = alignment
        textView.textContainerInset = UIEdgeInsets(
            top: look.inset.height,
            left: look.inset.width,
            bottom: look.inset.height,
            right: look.inset.width
        )
        textView.textColor = look.color
        background = look.background
        textView.textContainer.lineFragmentPadding = 0
        textView.delegate = self
    }

    var text: String {
        textView?.text ?? (control as? UITextField)?.text ?? (control as? _Combo)?.choice ?? ""
    }

    var rich: NSAttributedString {
        get { textView.map { NSAttributedString(attributedString: $0.textStorage) } ?? NSAttributedString(string: text) }
        set { textView?.textStorage.setAttributedString(newValue) }
    }

    var typing: TextAttributes {
        get { textView?.typingAttributes ?? [:] }
        set { textView?.typingAttributes = newValue }
    }

    var background: UIColor? {
        get { textView?.backgroundColor }
        set { textView?.backgroundColor = newValue }
    }

    var accessory: UIView? {
        get { control.inputAccessoryView }
        set {
            textView?.inputAccessoryView = newValue
            (control as? UITextField)?.inputAccessoryView = newValue
        }
    }

    private var textView: UITextView? {
        control as? UITextView
    }

    var _styled: (NSTextStorage, NSRange)? {
        textView.map { ($0.textStorage, $0.selectedRange) }
    }

    func _styling(_ range: NSRange, _ body: () -> Void) {
        guard let storage = textView?.textStorage else { return }
        _undoable(storage.attributedSubstring(from: range), at: range)
        body()
        _resize()
    }

    func _focus(selecting: Bool) {
        control.takeFocus()
        if let textView {
            let end = (textView.text as NSString).length
            textView.selectedRange = selecting ? NSRange(location: 0, length: end) : NSRange(location: end, length: 0)
        } else if let field = control as? UITextField {
            field.selectedTextRange = field.textRange(from: field.beginningOfDocument, to: field.endOfDocument)
        }
    }

    func _filtered() {}

    func choose(_ row: Int?) {
        if let row { (control as? _Combo)?.choose(row) }
    }

    func press(_ event: PointerEvent) {
        guard let textView else { return }
        box.layoutIfNeeded()
        guard let spot = textView.closestPosition(to: textView.convert(event.windowLocation, from: nil)) else { return }
        let count = event.isPressed ? event.clickCount : 1
        let unit: UITextGranularity? = count == 2 ? .word : count > 2 ? .paragraph : nil
        textView.selectedTextRange = unit.flatMap {
            textView.tokenizer.rangeEnclosingPosition(spot, with: $0, inDirection: .storage(.forward))
        } ?? textView.textRange(from: spot, to: spot)
    }

    func textViewDidChange(_ textView: UITextView) {
        _resize()
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
        onSelect?()
    }

    func textViewDidEndEditing(_ textView: UITextView) {
        _end(.commit)
    }

    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        _change(textView.text, range, text, clip: false) {
            textView.text = $0
            textView.selectedRange = NSRange(location: $1, length: 0)
        }
    }

    func textFieldShouldReturn(_ field: UITextField) -> Bool {
        _ = command(.newline, multiline: false)
        return false
    }

    func textFieldDidEndEditing(_ field: UITextField) {
        _end(.commit)
    }

    func textField(_ field: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
        _change(field.text ?? "", range, string, clip: true) { text, caret in
            field.text = text
            let spot = field.position(from: field.beginningOfDocument, offset: caret)
            field.selectedTextRange = spot.flatMap { field.textRange(from: $0, to: $0) }
        }
    }

    @objc private func _edited() {
        _resize()
    }

    private func _undoable(_ old: NSAttributedString, at range: NSRange) {
        typingUndo.registerUndo(withTarget: self) { editor in
            guard let storage = editor.textView?.textStorage, NSMaxRange(range) <= storage.length else { return }
            editor._undoable(storage.attributedSubstring(from: range), at: range)
            storage.beginEditing()
            old.enumerateAttributes(in: NSRange(location: 0, length: old.length)) { attrs, run, _ in
                storage.setAttributes(attrs, range: NSRange(location: range.location + run.location, length: run.length))
            }
            storage.endEditing()
            editor._resize()
            editor.onSelect?()
        }
    }
}

final class ScaledBox: UIView {
    var base: CGSize
    var undo: UndoManager?
    var onKey: ((KeyCommand) -> Bool)?
    private let content: UIView
    private let font: UIFont

    init(content: UIView, base: CGSize, font: UIFont) {
        self.content = content
        self.base = base
        self.font = font
        super.init(frame: .zero)
        addSubview(content)
    }

    required init?(coder: NSCoder) {
        nil
    }

    override var undoManager: UndoManager? {
        undo ?? super.undoManager
    }

    override var keyCommands: [UIKeyCommand]? {
        guard onKey != nil else { return nil }
        return [KeyCommand.tab, .backtab, .cancel].compactMap { UIKeyCommand($0, action: #selector(_key(_:))) }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let zoom = bounds.size.zoom(over: base)
        switch content {
        case let scroll as UIScrollView:
            scroll.bounds.size = CGSize(width: bounds.width / zoom, height: bounds.height / zoom)
            scroll.transform = CGAffineTransform(scaleX: zoom, y: zoom)
            scroll.center = CGPoint(x: bounds.midX, y: bounds.midY)
            scroll._sharpen(backingScale * zoom)
        case let control as _Fonted:
            content.frame = bounds
            control.font = font.resized(max(1, font.pointSize * zoom))
        default:
            content.frame = bounds
        }
    }

    @objc private func _key(_ sender: UIKeyCommand) {
        if let key = KeyCommand(sender) { _ = onKey?(key) }
    }
}

@MainActor
private protocol _Fonted: AnyObject {
    var font: UIFont? { get set }
}

extension UITextField: _Fonted {}

private final class _TextView: UITextView {
    override func layoutSubviews() {
        super.layoutSubviews()
        subviews.forEach { $0._sharpen(contentScaleFactor) }
    }
}

private final class _Combo: UIButton, _Fonted {
    var onPick: ((Int) -> Void)?
    var font: UIFont? {
        didSet { _restyle() }
    }

    private let options: [String]
    private var current: Int?

    init(_ options: [String], choice: String) {
        self.options = options
        current = options.firstIndex(of: choice)
        super.init(frame: .zero)
        var config = UIButton.Configuration.plain()
        config.title = choice
        config.image = UIImage(systemName: "chevron.up.chevron.down")
        config.imagePlacement = .trailing
        config.imagePadding = 4
        config.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 2, bottom: 0, trailing: 2)
        config.baseForegroundColor = .label
        config.background.backgroundColor = .systemBackground
        configuration = config
        contentHorizontalAlignment = .leading
        showsMenuAsPrimaryAction = true
        _rebuild()
    }

    required init?(coder: NSCoder) {
        nil
    }

    var choice: String {
        configuration?.title ?? ""
    }

    func choose(_ row: Int) {
        guard options.indices.contains(row) else { return }
        current = row
        configuration?.title = options[row]
        _rebuild()
    }

    private func _rebuild() {
        menu = UIMenu(children: options.enumerated().map { row, title in
            UIAction(title: title, state: row == current ? .on : .off) { [weak self] _ in
                self?.choose(row)
                self?.onPick?(row)
            }
        })
    }

    private func _restyle() {
        let font = font
        configuration?.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attrs in
            var out = attrs
            out.font = font
            return out
        }
        configuration?.preferredSymbolConfigurationForImage = font.map { UIImage.SymbolConfiguration(font: $0, scale: .small) }
    }
}

private extension UIView {
    func _sharpen(_ scale: CGFloat) {
        contentScaleFactor = scale
        subviews.forEach { $0._sharpen(scale) }
    }
}
#endif
