#if os(iOS)
import UIKit

final class EditCanvas: EditorHost, PinchHidden {
    var onDetach: (() -> Void)?
    var onZoom: ((CGFloat) -> Void)?
    var passes: ((CGPoint) -> Bool)?
    private var size = CGSize.zero

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != size else { return }
        size = bounds.size
        if let zoom = (superview as? PageHosting)?.zoom { onZoom?(zoom) }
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

extension ContentTextBox {
    static let verticalLayout = false

    static func _makeView(_ container: NSTextContainer) -> EditorTextView {
        EditorTextView(frame: .zero, textContainer: container)
    }

    var string: String {
        view.text ?? ""
    }

    var selection: NSRange {
        get { view.selectedRange }
        set { view.selectedRange = newValue }
    }

    func rescale(to zoom: CGFloat) {
        guard zoom != self.zoom else { return }
        view.rescale(by: zoom / self.zoom)
        self.zoom = zoom
        reflow()
    }

    func _setUp() {
        canvas.undo = undo
        view.allowsEditingTextAttributes = true
        view.backgroundColor = .clear
        view.isScrollEnabled = false
        view.contentInsetAdjustmentBehavior = .never
        view.textContainerInset = .zero
    }

    func _adopt(_ typing: TextAttributes) {
        view.adopt(typing)
    }

    func _orient() {}

    func _index(at point: CGPoint) -> Int {
        guard let position = view.closestPosition(to: point) else { return 0 }
        return view.offset(from: view.beginningOfDocument, to: position)
    }

    func _place(_ frame: CGRect, angle: CGFloat) {
        view.bounds.size = frame.size
        view.center = CGPoint(x: frame.midX, y: frame.midY)
        view.transform = CGAffineTransform(rotationAngle: angle)
    }

    func _restyle(_ range: NSRange, _ body: () -> Void) {
        view.restyle(range, body)
    }
}
#endif
