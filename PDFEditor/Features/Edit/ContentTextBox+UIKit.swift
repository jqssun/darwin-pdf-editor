#if os(iOS)
import UIKit

final class EditCanvas: UIView {
    var onDetach: (() -> Void)?
    var passes: ((CGPoint) -> Bool)?

    override var frame: CGRect {
        didSet { if frame.size != oldValue.size, !subviews.isEmpty { onDetach?() } }
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if passes?(point) == true { return nil }
        let view = super.hitTest(point, with: event)
        return view === self ? nil : view
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { onDetach?() }
    }
}

final class ContentTextView: UITextView {
    var undo: UndoManager?
    var onCancel: (() -> Void)?

    override var undoManager: UndoManager? {
        undo ?? super.undoManager
    }

    override var keyCommands: [UIKeyCommand]? {
        (super.keyCommands ?? []) + [UIKeyCommand(.cancel, action: #selector(_cancel))].compactMap(\.self)
    }

    @objc private func _cancel() {
        onCancel?()
    }
}

extension ContentTextBox {
    static let verticalLayout = false

    static func _makeView() -> ContentTextView {
        if #available(iOS 16, *) { return ContentTextView(usingTextLayoutManager: false) }
        return ContentTextView()
    }

    var storage: NSTextStorage? {
        view.textStorage
    }

    var manager: NSLayoutManager? {
        view.layoutManager
    }

    var container: NSTextContainer? {
        view.textContainer
    }

    var string: String {
        view.text ?? ""
    }

    var selection: NSRange {
        get { view.selectedRange }
        set { view.selectedRange = newValue }
    }

    func _setUp() {
        view.undo = undo
        view.allowsEditingTextAttributes = true
        view.backgroundColor = .clear
        view.isScrollEnabled = false
        view.contentInsetAdjustmentBehavior = .never
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.textContainer.widthTracksTextView = false
        view.textContainer.heightTracksTextView = false
    }

    func _defaults(_ typing: [NSAttributedString.Key: Any]) {
        view.font = typing[.font] as? UIFont
        view.textColor = typing[.foregroundColor] as? UIColor
        view.textAlignment = (typing[.paragraphStyle] as? NSParagraphStyle)?.alignment ?? .natural
    }

    func _orient() {}

    func _index(at point: CGPoint) -> Int {
        guard let position = view.closestPosition(to: point) else { return 0 }
        return view.offset(from: view.beginningOfDocument, to: position)
    }

    func _place(_ frame: CGRect, angle: CGFloat) {
        view.transform = .identity
        view.frame = frame
        view.transform = CGAffineTransform(rotationAngle: angle)
    }

    func _willChange(_ range: NSRange) -> Bool {
        guard let old = storage?.attributedSubstring(from: range) else { return false }
        undo.registerUndo(withTarget: self) { $0._revert(range, to: old) }
        return true
    }

    func _didChange() {
        if storage?.length == 0 { _defaults(view.typingAttributes) }
        view.delegate?.textViewDidChange?(view)
    }

    private func _revert(_ range: NSRange, to old: NSAttributedString) {
        guard _willChange(range) else { return }
        storage?.replaceCharacters(in: range, with: old)
        _didChange()
    }
}
#endif
