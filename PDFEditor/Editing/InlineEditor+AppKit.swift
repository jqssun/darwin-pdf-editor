#if os(macOS)
import AppKit

extension InlineEditor: NSComboBoxDelegate, NSTextViewDelegate {
    static func _control(_ style: Style, text: String, alignment: NSTextAlignment, look: Look) -> NSView {
        switch style {
        case .multiline, .rich:
            let scroll = NSTextView.scrollableTextView()
            scroll.hasVerticalScroller = false
            scroll.drawsBackground = false
            return scroll
        case let .combo(options):
            let combo = NSComboBox()
            combo.addItems(withObjectValues: options)
            combo.completes = true
            combo.bezelStyle = .squareBezel
            combo.drawsBackground = true
            combo.backgroundColor = .textBackgroundColor
            combo.alignment = .left
            combo.stringValue = text
            return combo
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
            return field
        }
    }

    func _setUp(_ style: Style, text: String, font: NSFont, alignment: NSTextAlignment, look: Look) {
        (control as? NSTextField)?.delegate = self
        guard let textView else { return }
        if case .rich = style { textView.isRichText = true } else { textView.isRichText = false }
        textView.allowsUndo = true
        textView.string = text
        textView.font = font
        textView.alignment = alignment
        textView.textContainerInset = look.inset
        textView.textColor = look.color
        background = look.background
        textView.textContainer?.lineFragmentPadding = 0
        textView.delegate = self
    }

    var text: String {
        textView?.string ?? (control as? NSTextField)?.stringValue ?? ""
    }

    var rich: NSAttributedString {
        get { textView.map { NSAttributedString(attributedString: $0.attributedString()) } ?? NSAttributedString(string: text) }
        set { textView?.textStorage?.setAttributedString(newValue) }
    }

    var typing: TextAttributes {
        get { textView?.typingAttributes ?? [:] }
        set { textView?.typingAttributes = newValue }
    }

    var background: NSColor? {
        get { textView?.drawsBackground == true ? textView?.backgroundColor : nil }
        set {
            textView?.drawsBackground = newValue != nil
            textView?.backgroundColor = newValue ?? .clear
        }
    }

    private var textView: NSTextView? {
        (control as? NSScrollView)?.documentView as? NSTextView
    }

    var _styled: (NSTextStorage, NSRange)? {
        guard let textView, let storage = textView.textStorage else { return nil }
        return (storage, textView.selectedRange())
    }

    func _styling(_ range: NSRange, _ body: () -> Void) {
        guard let textView, textView.shouldChangeText(in: range, replacementString: nil) else { return }
        body()
        textView.didChangeText()
    }

    func _focus(selecting: Bool) {
        (textView ?? control).takeFocus()
        if selecting {
            textView?.selectAll(nil)
        } else {
            textView?.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        }
    }

    func _filtered() {
        (control as? NSTextField)?.formatter = filter.map(KeystrokeFormatter.init)
    }

    func choose(_ row: Int?) {
        if let row { (control as? NSComboBox)?.selectItem(at: row) }
    }

    func comboBoxSelectionDidChange(_ notification: Notification) {
        guard let combo = control as? NSComboBox, combo.indexOfSelectedItem >= 0 else { return }
        onPick?(combo.indexOfSelectedItem)
    }

    func press(_ event: PointerEvent) {
        guard let textView, let event = event.native else { return }
        guard event.type == .leftMouseUp else { return textView.mouseDown(with: event) }
        let click = { (type: NSEvent.EventType) in
            NSEvent.mouseEvent(
                with: type,
                location: event.locationInWindow,
                modifierFlags: [],
                timestamp: event.timestamp,
                windowNumber: event.windowNumber,
                context: nil,
                eventNumber: 0,
                clickCount: 1,
                pressure: 1
            )
        }
        guard let down = click(.leftMouseDown), let up = click(.leftMouseUp) else { return }
        NSApp.postEvent(up, atStart: true)
        textView.mouseDown(with: down)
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

    func undoManager(for view: NSTextView) -> UndoManager? {
        typingUndo
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        onSelect?()
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        _end(.commit)
    }

    func textDidEndEditing(_ notification: Notification) {
        _end(.commit)
    }

    func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString text: String?) -> Bool {
        guard let text else { return true }
        return _change(textView.string, range, text, clip: false) {
            textView.string = $0
            textView.setSelectedRange(NSRange(location: $1, length: 0))
        }
    }

    private func _command(_ selector: Selector, multiline: Bool) -> Bool {
        KeyCommand(selector).map { command($0, multiline: multiline) } ?? false
    }
}

private final class KeystrokeFormatter: Formatter {
    private let filter: InlineEditor.Filter

    init(_ filter: @escaping InlineEditor.Filter) {
        self.filter = filter
        super.init()
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func string(for obj: Any?) -> String? {
        obj as? String
    }

    override func getObjectValue(
        _ obj: AutoreleasingUnsafeMutablePointer<AnyObject?>?,
        for string: String,
        errorDescription error: AutoreleasingUnsafeMutablePointer<NSString?>?
    ) -> Bool {
        obj?.pointee = string as NSString
        return true
    }

    override func isPartialStringValid(
        _ partial: AutoreleasingUnsafeMutablePointer<NSString>,
        proposedSelectedRange proposed: NSRangePointer?,
        originalString original: String,
        originalSelectedRange selection: NSRange,
        errorDescription error: AutoreleasingUnsafeMutablePointer<NSString?>?
    ) -> Bool {
        let old = original as NSString, new = partial.pointee
        var start = 0
        while start < min(selection.location, old.length, new.length), old.character(at: start) == new.character(at: start) {
            start += 1
        }
        var tail = 0
        let maxTail = max(0, min(old.length - start, new.length - start, old.length - selection.upperBound))
        while tail < maxTail, old.character(at: old.length - 1 - tail) == new.character(at: new.length - 1 - tail) {
            tail += 1
        }
        let range = NSRange(location: start, length: old.length - start - tail)
        let change = new.substring(with: NSRange(location: start, length: new.length - start - tail))
        let filter = filter
        guard let result = MainActor.assumeIsolated({ filter(original, range, change) }) else { return false }
        guard result.text != new as String else { return true }
        partial.pointee = result.text as NSString
        proposed?.pointee = NSRange(location: result.caret, length: 0)
        return false
    }
}

final class ScaledBox: NSView {
    var base: CGSize
    private let content: NSView
    private let font: NSFont

    init(content: NSView, base: CGSize, font: NSFont) {
        self.content = content
        self.base = base
        self.font = font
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
        let scrolled = (content as? NSScrollView)?.contentView.bounds.origin ?? .zero
        super.setFrameSize(size)
        content.frame = bounds
        let zoom = size.zoom(over: base)
        switch content {
        case let control as NSControl:
            control.font = font.resized(max(1, font.pointSize * zoom))
        case let scroll as NSScrollView:
            scroll.minMagnification = min(scroll.minMagnification, zoom)
            scroll.maxMagnification = max(scroll.maxMagnification, zoom)
            scroll.setMagnification(zoom, centeredAt: .zero)
            guard let text = scroll.documentView as? NSTextView else { break }
            let visible = CGSize(width: size.width / zoom, height: size.height / zoom)
            text.minSize = visible
            text.frame.size.width = visible.width
            text.sizeToFit()
            scroll.scrollClip(to: scrolled)
        default:
            break
        }
    }
}
#endif
