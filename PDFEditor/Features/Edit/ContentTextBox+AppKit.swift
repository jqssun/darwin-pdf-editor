#if os(macOS)
import AppKit

final class EditCanvas: NSView {
    var onDetach: (() -> Void)?
    var passes: ((CGPoint) -> Bool)?

    override var isFlipped: Bool {
        true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        if passes?(convert(point, from: superview)) == true { return nil }
        let view = super.hitTest(point)
        return view === self ? nil : view
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { onDetach?() }
    }

    override func setFrameSize(_ size: NSSize) {
        let changed = size != frame.size && !subviews.isEmpty
        super.setFrameSize(size)
        if changed { onDetach?() }
    }
}

extension ContentTextBox {
    static let verticalLayout = true

    static func _makeView() -> NSTextView {
        NSTextView(usingTextLayoutManager: false)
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
        view.string
    }

    var selection: NSRange {
        get { view.selectedRange() }
        set { view.setSelectedRange(newValue) }
    }

    func _setUp() {
        view.isRichText = true
        view.allowsUndo = true
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.wantsLayer = true
        view.textContainer?.widthTracksTextView = false
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
    }

    func _defaults(_ typing: [NSAttributedString.Key: Any]) {}

    func _orient() {
        let orientation: NSLayoutManager.TextLayoutOrientation = place.vertical ? .vertical : .horizontal
        if view.layoutOrientation != orientation { view.setLayoutOrientation(orientation) }
    }

    func _index(at point: CGPoint) -> Int {
        view.characterIndexForInsertion(at: point)
    }

    func _place(_ frame: CGRect, angle: CGFloat) {
        view.frameCenterRotation = 0
        view.frame = frame
        view.frameCenterRotation = angle * 180 / .pi
    }

    func _willChange(_ range: NSRange) -> Bool {
        view.shouldChangeText(in: range, replacementString: nil)
    }

    func _didChange() {
        view.didChangeText()
    }
}
#endif
