import AppKit

typealias TextAttributes = [NSAttributedString.Key: Any]

@MainActor
final class InlineEditor: NSObject, NSComboBoxDelegate, NSTextViewDelegate {
    enum Style {
        case line, secure, multiline, rich
        case combo([String])
    }

    enum End {
        case commit, next, previous, cancel
    }

    typealias Filter = @MainActor (_ text: String, _ range: NSRange, _ change: String) -> (text: String, caret: Int)?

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
    var resize: ((NSAttributedString, TextAttributes) -> CGRect)?
    var onEnd: ((End) -> Void)?
    var onSelect: (() -> Void)?
    var onPick: ((Int) -> Void)?
    var inert = false
    var filter: Filter? {
        didSet { (control as? NSTextField)?.formatter = filter.map(KeystrokeFormatter.init) }
    }

    private let control: NSView
    private weak var host: PageHosting?
    private var ended = false
    private let typingUndo = UndoManager()

    init(style: Style, text: String, font: NSFont, alignment: NSTextAlignment = .natural, rect: CGRect, page: Int, look: Look) {
        self.rect = rect
        self.page = page
        switch style {
        case .multiline, .rich:
            let scroll = NSTextView.scrollableTextView()
            scroll.hasVerticalScroller = false
            scroll.drawsBackground = false
            control = scroll
        case let .combo(options):
            let combo = NSComboBox()
            combo.addItems(withObjectValues: options)
            combo.completes = true
            combo.bezelStyle = .squareBezel
            combo.drawsBackground = true
            combo.backgroundColor = .textBackgroundColor
            combo.alignment = .left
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
        box = ScaledBox(content: control, base: rect.size, font: font)
        super.init()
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

    func restyle(paragraphs: Bool, _ change: (TextAttributes) -> TextAttributes) {
        guard let textView, let storage = textView.textStorage else { return }
        let selected = textView.selectedRange()
        let range = paragraphs ? (storage.string as NSString).paragraphRange(for: selected) : selected
        if range.length > 0, textView.shouldChangeText(in: range, replacementString: nil) {
            storage.restyle(range, change)
            textView.didChangeText()
        }
        textView.typingAttributes = change(textView.typingAttributes)
        onSelect?()
    }

    func show(in host: PageHosting, selecting: Bool = true) {
        self.host = host
        host.host(box, over: rect, page: page)
        box.window?.makeFirstResponder(textView ?? control)
        if selecting {
            textView?.selectAll(nil)
        } else {
            textView?.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        }
        box.scrollToVisible(box.bounds)
    }

    func choose(_ row: Int?) {
        if let row { (control as? NSComboBox)?.selectItem(at: row) }
    }

    func comboBoxSelectionDidChange(_ notification: Notification) {
        guard let combo = control as? NSComboBox, combo.indexOfSelectedItem >= 0 else { return }
        onPick?(combo.indexOfSelectedItem)
    }

    func press(_ event: NSEvent) {
        guard let textView else { return }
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
        let proposed = (textView.string as NSString).replacingCharacters(in: range, with: text)
        guard maxLength <= 0 || proposed.count <= maxLength else { return false }
        guard let filter else { return true }
        guard let result = filter(textView.string, range, text) else { return false }
        guard result.text != proposed else { return true }
        textView.string = result.text
        textView.setSelectedRange(NSRange(location: result.caret, length: 0))
        return false
    }

    private func _resize() {
        guard let resize, let host else { return }
        rect = resize(rich, typing)
        box.base = rect.size
        host.host(box, over: rect, page: page)
    }

    private func _command(_ selector: Selector, multiline: Bool) -> Bool {
        let keys = [
            #selector(NSResponder.insertNewline(_:)),
            #selector(NSResponder.insertTab(_:)),
            #selector(NSResponder.insertBacktab(_:)),
            #selector(NSResponder.cancelOperation(_:))
        ]
        if inert { return keys.contains(selector) }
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
        let zoom = base.width * base.height > 0 ? sqrt(size.width * size.height / (base.width * base.height)) : 1
        switch content {
        case let control as NSControl:
            control.font = NSFont(descriptor: font.fontDescriptor, size: max(1, font.pointSize * zoom)) ?? font
        case let scroll as NSScrollView:
            scroll.minMagnification = min(scroll.minMagnification, zoom)
            scroll.maxMagnification = max(scroll.maxMagnification, zoom)
            scroll.setMagnification(zoom, centeredAt: .zero)
            guard let text = scroll.documentView as? NSTextView else { break }
            let visible = CGSize(width: size.width / zoom, height: size.height / zoom)
            text.minSize = visible
            text.frame.size.width = visible.width
            text.sizeToFit()
            let clip = scroll.contentView
            clip.scroll(to: clip.constrainBoundsRect(CGRect(origin: scrolled, size: clip.bounds.size)).origin)
            scroll.reflectScrolledClipView(clip)
        default:
            break
        }
    }
}

extension NSMutableAttributedString {
    func restyle(_ range: NSRange, _ change: (TextAttributes) -> TextAttributes) {
        beginEditing()
        enumerateAttributes(in: range) { attrs, run, _ in
            setAttributes(change(attrs), range: run)
        }
        endEditing()
    }
}
