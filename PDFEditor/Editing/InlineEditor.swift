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
        static let form = Look(color: .text, background: .textBackground.withAlphaComponent(0.9), inset: CGSize(width: 2, height: 0))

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
        box = ScaledBox(content: control, font: font)
        super.init()
        _setUp(style, text: text, font: font, alignment: alignment, look: look)
    }

    func restyle(paragraphs: Bool, _ change: (TextAttributes) -> TextAttributes) {
        guard case let (string, selected)? = _selection else { return }
        let range = paragraphs ? (string as NSString).paragraphRange(for: selected) : selected
        if range.length > 0 { _restyle(range, change) }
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

    func close(refocus: Bool = true) {
        ended = true
        host?.unhost(box, refocus: refocus)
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
        host.host(box, over: rect, page: page)
    }

    func _end(_ end: End) {
        guard !ended else { return }
        ended = true
        onEnd?(end)
    }
}

extension NSAttributedString {
    var rtf: Data? {
        try? data(from: NSRange(location: 0, length: length), documentAttributes: [.documentType: DocumentType.rtf])
    }

    func scaled(by factor: CGFloat) -> NSAttributedString {
        let out = NSMutableAttributedString(attributedString: self)
        out.restyle(NSRange(location: 0, length: out.length)) { $0.scaled(by: factor) }
        return out
    }
}

extension TextAttributes {
    func scaled(by factor: CGFloat) -> TextAttributes {
        var out = self
        if let font = self[.font] as? PlatformFont { out[.font] = font.withSize(font.pointSize * factor) }
        if let style = (self[.paragraphStyle] as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle {
            style.minimumLineHeight *= factor
            style.maximumLineHeight *= factor
            style.firstLineHeadIndent *= factor
            style.headIndent *= factor
            style.lineSpacing *= factor
            out[.paragraphStyle] = style
        }
        if let kern = self[.kern] as? CGFloat { out[.kern] = kern * factor }
        return out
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
