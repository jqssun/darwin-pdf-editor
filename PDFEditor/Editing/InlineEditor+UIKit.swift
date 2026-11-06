#if os(iOS)
import UIKit

extension InlineEditor: UITextViewDelegate, UITextFieldDelegate {
    static func _control(_ style: Style, text: String, alignment: NSTextAlignment, look: Look) -> UIView {
        switch style {
        case .multiline, .rich:
            let view = EditorTextView()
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
        box.listen([.tab, .backtab, .cancel]) { [weak self] key in
            guard let self else { return }
            _ = command(key, multiline: textView != nil)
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
        get { textView.map { $0.textStorage.scaled(by: 1 / box.zoom) } ?? NSAttributedString(string: text) }
        set { textView?.textStorage.setAttributedString(newValue.scaled(by: box.zoom)) }
    }

    var typing: TextAttributes {
        get { textView?.typingAttributes.scaled(by: 1 / box.zoom) ?? [:] }
        set { textView?.adopt(newValue.scaled(by: box.zoom)) }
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
            (control as? _Combo)?.accessory = newValue
        }
    }

    private var textView: EditorTextView? {
        control as? EditorTextView
    }

    var _selection: (String, NSRange)? {
        textView.map { ($0.textStorage.string, $0.selectedRange) }
    }

    func _restyle(_ range: NSRange, _ change: (TextAttributes) -> TextAttributes) {
        guard let textView else { return }
        let zoom = box.zoom
        textView.restyle(range) {
            textView.textStorage.restyle(range) { change($0.scaled(by: 1 / zoom)).scaled(by: zoom) }
        }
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
        self.textView?.retype()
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
}

@MainActor
protocol Zoomable: AnyObject {
    func zoom(from old: CGFloat, to new: CGFloat)
}

class EditorHost: UIView {
    var undo: UndoManager?
    private var keys: [UIKeyCommand]?
    private var onKey: ((KeyCommand) -> Void)?

    func listen(_ keys: [KeyCommand], _ handler: @escaping (KeyCommand) -> Void) {
        self.keys = keys.compactMap { UIKeyCommand($0, action: #selector(_key(_:))) }
        onKey = handler
    }

    override var undoManager: UndoManager? {
        undo ?? super.undoManager
    }

    override var keyCommands: [UIKeyCommand]? {
        keys
    }

    @objc private func _key(_ sender: UIKeyCommand) {
        if let key = KeyCommand(sender) { onKey?(key) }
    }
}

final class ScaledBox: EditorHost, PinchHidden {
    private(set) var zoom: CGFloat = 1
    private let content: UIView
    private let font: UIFont

    init(content: UIView, font: UIFont) {
        self.content = content
        self.font = font
        super.init(frame: .zero)
        addSubview(content)
        _fit()
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        content.frame = bounds
        guard let next = (superview as? PageHosting)?.zoom, next != zoom else { return }
        let old = zoom
        zoom = next
        (content as? Zoomable)?.zoom(from: old, to: next)
        _fit()
    }

    private func _fit() {
        (content as? _Fonted)?.font = font.resized(max(1, font.pointSize * zoom))
    }
}

final class EditorTextView: UITextView, Zoomable {
    private var typed: TextAttributes?

    override var undoManager: UndoManager? {
        (superview as? EditorHost)?.undo ?? super.undoManager
    }

    func adopt(_ typing: TextAttributes) {
        typed = typing
        typingAttributes = typing
        guard textStorage.length == 0 else { return }
        font = typing[.font] as? UIFont
        textColor = typing[.foregroundColor] as? UIColor
        textAlignment = (typing[.paragraphStyle] as? NSParagraphStyle)?.alignment ?? .natural
    }

    func retype() {
        if textStorage.length == 0, let typed { typingAttributes = typed }
    }

    func restyle(_ range: NSRange, _ body: () -> Void) {
        _record(range)
        body()
        changed()
    }

    func changed() {
        if textStorage.length == 0 { adopt(typingAttributes) }
        delegate?.textViewDidChange?(self)
    }

    func rescale(by factor: CGFloat) {
        textStorage.restyle(NSRange(location: 0, length: textStorage.length)) { $0.scaled(by: factor) }
        let typing = typingAttributes.scaled(by: factor)
        typed = typed?.scaled(by: factor)
        if textStorage.length == 0, let font { self.font = font.withSize(font.pointSize * factor) }
        typingAttributes = typing
        let inset = textContainerInset
        textContainerInset = UIEdgeInsets(
            top: inset.top * factor,
            left: inset.left * factor,
            bottom: inset.bottom * factor,
            right: inset.right * factor
        )
        undoManager?.removeAllActions()
    }

    func zoom(from old: CGFloat, to new: CGFloat) {
        rescale(by: new / old)
    }

    private func _record(_ range: NSRange) {
        let old = textStorage.attributedSubstring(from: range)
        undoManager?.registerUndo(withTarget: self) { view in
            let storage = view.textStorage
            guard NSMaxRange(range) <= storage.length else { return }
            view._record(range)
            storage.beginEditing()
            old.enumerateAttributes(in: NSRange(location: 0, length: old.length)) { attrs, run, _ in
                storage.setAttributes(attrs, range: NSRange(location: range.location + run.location, length: run.length))
            }
            storage.endEditing()
            view.changed()
            view.delegate?.textViewDidChangeSelection?(view)
        }
    }
}

@MainActor
private protocol _Fonted: AnyObject {
    var font: UIFont? { get set }
}

extension UITextField: _Fonted {}

private final class _Combo: UIButton, _Fonted {
    var onPick: ((Int) -> Void)?
    var accessory: UIView?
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

    override var canBecomeFirstResponder: Bool {
        true
    }

    override var inputAccessoryView: UIView? {
        accessory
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
#endif
