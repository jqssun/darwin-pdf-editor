import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

typealias TextAttributes = [NSAttributedString.Key: Any]

@MainActor
final class InlineEditor: NSObject {
    enum Style {
        case line, secure, multiline, rich
        case combo([String])
    }

    enum End {
        case commit, next, previous, cancel
    }

    typealias Filter = @MainActor (_ text: String, _ range: NSRange, _ change: String) -> (text: String, caret: Int)?

    struct Look {
        #if os(macOS)
        private static let _ink: (text: PlatformColor, paper: PlatformColor) = (.textColor, .textBackgroundColor)
        #else
        private static let _ink: (text: PlatformColor, paper: PlatformColor) = (.label, .systemBackground)
        #endif

        static let form = Look(color: _ink.text, background: _ink.paper.withAlphaComponent(0.9), inset: CGSize(width: 2, height: 0))

        let color: PlatformColor
        let background: PlatformColor?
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
        didSet { _filtered() }
    }

    let control: PlatformView
    weak var host: PageHosting?
    let typingUndo = UndoManager()
    private var ended = false

    init(style: Style, text: String, font: PlatformFont, alignment: NSTextAlignment = .natural, rect: CGRect, page: Int, look: Look) {
        self.rect = rect
        self.page = page
        control = Self._control(style, text: text, alignment: alignment, look: look)
        box = ScaledBox(content: control, base: rect.size, font: font)
        super.init()
        _setUp(style, text: text, font: font, alignment: alignment, look: look)
    }

    func restyle(paragraphs: Bool, _ change: (TextAttributes) -> TextAttributes) {
        guard case let (storage, selected)? = _styled else { return }
        let range = paragraphs ? (storage.string as NSString).paragraphRange(for: selected) : selected
        if range.length > 0 {
            _styling(range) { storage.restyle(range, change) }
        }
        typing = change(typing)
        onSelect?()
    }

    func show(in host: PageHosting, selecting: Bool = true) {
        self.host = host
        host.host(box, over: rect, page: page)
        _focus(selecting: selecting)
        box.scrollToVisible(box.bounds)
    }

    func commit() {
        _end(.commit)
    }

    func close() {
        ended = true
        host?.unhost(box)
    }

    func command(_ key: KeyCommand, multiline: Bool) -> Bool {
        if inert { return [.newline, .tab, .backtab, .cancel].contains(key) }
        switch key {
        case .newline where !multiline: _end(.commit)
        case .tab: _end(.next)
        case .backtab: _end(.previous)
        case .cancel: _end(.cancel)
        default: return false
        }
        return true
    }

    func _change(_ old: String, _ range: NSRange, _ change: String, clip: Bool, apply: (String, Int) -> Void) -> Bool {
        let proposed = (old as NSString).replacingCharacters(in: range, with: change)
        if !clip, maxLength > 0, proposed.count > maxLength { return false }
        var result = (text: proposed, caret: range.location + (change as NSString).length)
        if let filter {
            guard let filtered = filter(old, range, change) else { return false }
            result = filtered
        }
        if clip, maxLength > 0, result.text.count > maxLength {
            result.text = String(result.text.prefix(maxLength))
            result.caret = min(result.caret, (result.text as NSString).length)
        }
        guard result.text != proposed else { return true }
        apply(result.text, result.caret)
        return false
    }

    func _resize() {
        guard let resize, let host else { return }
        rect = resize(rich, typing)
        box.base = rect.size
        host.host(box, over: rect, page: page)
    }

    func _end(_ end: End) {
        guard !ended else { return }
        ended = true
        onEnd?(end)
    }
}

extension CGSize {
    func zoom(over base: CGSize) -> CGFloat {
        base.width * base.height > 0 ? sqrt(width * height / (base.width * base.height)) : 1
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
