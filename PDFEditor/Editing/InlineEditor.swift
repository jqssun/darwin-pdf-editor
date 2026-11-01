import AppKit

@MainActor
final class InlineEditor: NSObject, NSTextFieldDelegate, NSTextViewDelegate {
    enum Style {
        case line, secure, multiline
        case combo([String])
    }

    enum End {
        case commit, next, previous, cancel
    }

    struct Look {
        static let form = Look(
            color: .textColor,
            background: .textBackgroundColor.withAlphaComponent(0.9),
            inset: CGSize(width: 2, height: 0)
        )

        let color: NSColor
        let background: NSColor?
        let inset: CGSize
    }

    private(set) var rect: CGRect
    let page: Int
    let box: ScaledBox
    var maxLength = 0
    var resize: ((String) -> CGRect)?
    var onEnd: ((End) -> Void)?
    private let control: NSView
    private weak var host: PageHosting?
    private var ended = false

    init(style: Style, text: String, font: NSFont, alignment: NSTextAlignment = .natural, rect: CGRect, page: Int, look: Look) {
        self.rect = rect
        self.page = page
        switch style {
        case .multiline:
            let scroll = NSTextView.scrollableTextView()
            scroll.hasVerticalScroller = false
            scroll.drawsBackground = false
            control = scroll
        case let .combo(options):
            let combo = NSComboBox()
            combo.addItems(withObjectValues: options)
            combo.completes = true
            combo.stringValue = text
            control = combo
        case .line, .secure:
            let field: NSTextField = if case .secure = style { NSSecureTextField() } else { NSTextField() }
            field.stringValue = text
            field.isBordered = false
            field.isBezeled = false
            field.focusRingType = .none
            field.alignment = alignment
            field.textColor = look.color
            field.drawsBackground = look.background != nil
            field.backgroundColor = look.background
            field.cell?.isScrollable = true
            field.cell?.usesSingleLineMode = true
            field.lineBreakMode = .byClipping
            control = field
        }
        box = ScaledBox(content: control, base: rect.size, font: font, inset: look.inset)
        super.init()
        (control as? NSTextField)?.delegate = self
        guard let textView else { return }
        textView.isRichText = false
        textView.allowsUndo = false
        textView.string = text
        textView.alignment = alignment
        textView.textColor = look.color
        textView.drawsBackground = look.background != nil
        textView.backgroundColor = look.background ?? .clear
        textView.textContainer?.lineFragmentPadding = 0
        textView.delegate = self
    }

    var text: String {
        textView?.string ?? (control as? NSTextField)?.stringValue ?? ""
    }

    private var textView: NSTextView? {
        (control as? NSScrollView)?.documentView as? NSTextView
    }

    func show(in host: PageHosting) {
        self.host = host
        host.host(box, over: rect, page: page)
        box.window?.makeFirstResponder(textView ?? control)
        textView?.selectAll(nil)
        box.scrollToVisible(box.bounds)
    }

    func commit() {
        _end(.commit)
    }

    func close() {
        ended = true
        host?.unhost(box)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        _command(selector, multiline: false)
    }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        _command(selector, multiline: true)
    }

    func controlTextDidChange(_ notification: Notification) {
        if maxLength > 0, let field = control as? NSTextField, field.stringValue.count > maxLength {
            field.stringValue = String(field.stringValue.prefix(maxLength))
        }
        _resize()
    }

    func textDidChange(_ notification: Notification) {
        _resize()
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        _end(.commit)
    }

    func textDidEndEditing(_ notification: Notification) {
        _end(.commit)
    }

    func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString text: String?) -> Bool {
        guard maxLength > 0, let text else { return true }
        return (textView.string as NSString).replacingCharacters(in: range, with: text).count <= maxLength
    }

    private func _resize() {
        guard let resize, let host else { return }
        rect = resize(text)
        box.base = rect.size
        host.host(box, over: rect, page: page)
    }

    private func _command(_ selector: Selector, multiline: Bool) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)) where !multiline: _end(.commit)
        case #selector(NSResponder.insertTab(_:)): _end(.next)
        case #selector(NSResponder.insertBacktab(_:)): _end(.previous)
        case #selector(NSResponder.cancelOperation(_:)): _end(.cancel)
        default: return false
        }
        return true
    }

    private func _end(_ end: End) {
        guard !ended else { return }
        ended = true
        onEnd?(end)
    }
}

final class ScaledBox: NSView {
    var base: CGSize
    private let content: NSView
    private let font: NSFont
    private let inset: CGSize

    init(content: NSView, base: CGSize, font: NSFont, inset: CGSize) {
        self.content = content
        self.base = base
        self.font = font
        self.inset = inset
        super.init(frame: .zero)
        addSubview(content)
    }

    required init?(coder: NSCoder) {
        nil
    }

    override var isFlipped: Bool {
        true
    }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        content.frame = bounds
        let zoom = base.width * base.height > 0 ? sqrt(size.width * size.height / (base.width * base.height)) : 1
        let scaled = NSFont(descriptor: font.fontDescriptor, size: max(1, font.pointSize * zoom)) ?? font
        switch content {
        case let control as NSControl:
            control.font = scaled
        case let scroll as NSScrollView:
            let view = scroll.documentView as? NSTextView
            view?.font = scaled
            view?.textContainerInset = NSSize(width: inset.width * zoom, height: inset.height * zoom)
        default:
            break
        }
    }
}
