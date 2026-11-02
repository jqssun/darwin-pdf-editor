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

@MainActor
final class ContentTextBox {
    static let grips: [FrameHandle] = [.minXMidY, .maxXMidY]

    let index: Int
    let page: Page
    let content: PageContent
    let block: ContentTextBlock?
    let zoom: CGFloat
    let view = NSTextView(usingTextLayoutManager: false)
    let canvas = EditCanvas()
    let undo = UndoManager()
    var place: TextPlacement
    private(set) var frame = CGRect.null
    private(set) var focused = false

    init(_ block: ContentTextBlock?, hit: PageHit, place: TextPlacement, content: PageContent, typing: [NSAttributedString.Key: Any]) {
        index = hit.index
        page = hit.page
        zoom = hit.zoom
        self.block = block
        self.content = content
        self.place = place
        view.isRichText = true
        view.allowsUndo = true
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.wantsLayer = true
        view.textContainer?.widthTracksTextView = false
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        reflow()
        view.typingAttributes = Self._scaled(NSAttributedString(string: " ", attributes: typing), by: zoom).attributes(
            at: 0,
            effectiveRange: nil
        )
        canvas.addSubview(view)
        guard let block else { return }
        view.textStorage?.setAttributedString(Self._scaled(block.attributed(), by: zoom))
        guard let first = block.lines.first else { return }
        let ascent = Self._baseline(view) / zoom
        self.place.top = first.baseline + ascent
        self.place.ascent = ascent
    }

    var text: NSAttributedString {
        Self._scaled(view.textStorage ?? NSTextStorage(), by: 1 / zoom)
    }

    var minWidth: CGFloat {
        max(ContentEditing.minWidth(of: text), 10 / zoom)
    }

    var toPage: CGAffineTransform {
        CGAffineTransform(rotationAngle: place.angle)
    }

    var outer: CGRect {
        frame.insetBy(dx: -4 / zoom, dy: -4 / zoom)
    }

    var center: CGPoint {
        CGPoint(x: frame.midX, y: frame.midY).applying(toPage)
    }

    var stem: (edge: CGPoint, knob: CGPoint) {
        place.vertical
            ? (CGPoint(x: outer.minX, y: outer.midY), CGPoint(x: outer.minX - 20 / zoom, y: outer.midY))
            : (CGPoint(x: outer.midX, y: outer.maxY), CGPoint(x: outer.midX, y: outer.maxY + 20 / zoom))
    }

    func local(_ point: CGPoint) -> CGPoint {
        point.applying(toPage.inverted())
    }

    func axis(_ angle: CGFloat) -> CGSize {
        CGSize(width: cos(angle), height: sin(angle)).applying(PageGeometry(page: page, zoom: zoom).toView)
    }

    var resizeCursor: NSCursor {
        let line = axis(place.angle)
        return .resize(along: CGVector(dx: line.width, dy: line.height))
    }

    func grip(at point: CGPoint) -> FrameHandle? {
        FrameHandle.at(local(point), around: outer, zoom: zoom, among: Self.grips)
    }

    func turns(at point: CGPoint) -> Bool {
        local(point).distance(to: stem.knob) <= 6 / zoom
    }

    func owns(_ point: CGPoint) -> Bool {
        turns(at: point) || grip(at: point) != nil || outer.contains(local(point))
    }

    func index(at point: CGPoint) -> Int {
        let click = PageGeometry(page: page, zoom: zoom).viewPoint(point)
        return view.characterIndexForInsertion(at: view.convert(click, from: canvas))
    }

    func reflow() {
        let orientation: NSLayoutManager.TextLayoutOrientation = place.vertical ? .vertical : .horizontal
        if view.layoutOrientation != orientation { view.setLayoutOrientation(orientation) }
        view.textContainer?.containerSize = CGSize(width: place.width.map { $0 * zoom } ?? 1e6, height: 1e6)
    }

    func focus(_ caret: Int?) {
        focused = caret != nil
        guard let caret else {
            view.window?.makeFirstResponder(canvas.superview)
            return
        }
        view.window?.makeFirstResponder(view)
        view.setSelectedRange(NSRange(location: min(caret, view.string.utf16.count), length: 0))
    }

    func turn(to angle: CGFloat, around center: CGPoint) {
        place.angle = angle
        layout()
        let local = center.applying(CGAffineTransform(rotationAngle: -angle))
        place.left = local.x - frame.width / 2
        place.top = local.y + frame.height / 2
        layout()
    }

    func shift(by step: CGVector) {
        let shift = CGSize(width: step.dx, height: step.dy).applying(page.transform.inverted()).applying(toPage.inverted())
        place.left += shift.width
        place.top += shift.height
        layout()
    }

    func drag(_ drag: FrameDrag, limit: CGFloat, snap: FrameSnap?, to point: CGPoint) -> [(CGPoint, CGPoint)]? {
        let slack = 6 / zoom
        if let handle = drag.handle {
            let edge = (handle == .minXMidY ? drag.original.minX : drag.original.maxX) + point.x - drag.start.x
            var x = edge + (snap?.offset(CGPoint(x: edge, y: point.y), slack: slack).dx ?? 0)
            x = handle == .minXMidY ? min(x, drag.original.maxX - limit) : max(x, drag.original.minX + limit)
            let frame = drag.frame(at: CGPoint(x: x, y: point.y))
            place.left = frame.minX
            place.width = frame.width
            reflow()
        } else {
            guard frame != drag.original || drag.start.distance(to: point) * zoom > 3 else { return nil }
            var frame = drag.frame(at: point)
            if let shift = snap?.offset(frame, slack: slack) { frame = frame.offsetBy(dx: shift.dx, dy: shift.dy) }
            place.left = frame.minX
            place.top = frame.maxY
        }
        layout()
        let turn = toPage
        return (snap?.guides(frame) ?? []).map { ($0.0.applying(turn), $0.1.applying(turn)) }
    }

    @discardableResult
    func layout() -> Bool {
        guard let manager = view.layoutManager, let container = view.textContainer else { return false }
        manager.ensureLayout(for: container)
        let used = manager.usedRect(for: container).union(manager.extraLineFragmentRect)
        let height = max(used.height, 4) / zoom
        let reading = CGRect(x: place.left, y: place.top - height, width: place.width ?? max(used.width + 4, 8) / zoom, height: height)
        let middle = PageGeometry(page: page, zoom: zoom).viewPoint(CGPoint(x: reading.midX, y: reading.midY).applying(toPage))
        let upright = axis(place.vertical ? place.angle + .pi / 2 : place.angle)
        let size = place.vertical
            ? CGSize(width: reading.height * zoom, height: reading.width * zoom)
            : CGSize(width: reading.width * zoom, height: reading.height * zoom)
        view.frameCenterRotation = 0
        view.frame = CGRect(x: middle.x - size.width / 2, y: middle.y - size.height / 2, width: size.width, height: size.height)
        view.frameCenterRotation = atan2(upright.height, upright.width) * 180 / .pi
        guard reading != frame else { return false }
        frame = reading
        return true
    }

    var style: ContentTextStyle? {
        let storage = view.textStorage ?? NSTextStorage()
        let location = min(view.selectedRange().location, max(0, storage.length - 1))
        let attributes = storage.length > 0 ? storage.attributes(at: location, effectiveRange: nil) : view.typingAttributes
        guard let font = attributes[.font] as? NSFont else { return nil }
        return ContentTextStyle(
            font: font.withSize(font.pointSize / zoom),
            color: attributes[.foregroundColor] as? NSColor ?? .black,
            alignment: (attributes[.paragraphStyle] as? NSParagraphStyle)?.alignment ?? .left
        )
    }

    func apply(_ change: ContentTextChange) {
        guard let storage = view.textStorage else { return }
        var range = view.selectedRange()
        if range.length == 0 || { if case .alignment = change { true } else { false } }() {
            range = NSRange(location: 0, length: storage.length)
        }
        guard view.shouldChangeText(in: range, replacementString: nil) else { return }
        storage.beginEditing()
        switch change {
        case let .color(color):
            storage.addAttribute(.foregroundColor, value: color, range: range)
            view.typingAttributes[.foregroundColor] = color
        case let .alignment(alignment):
            storage.enumerateAttribute(.paragraphStyle, in: range) { value, part, _ in
                storage.addAttribute(.paragraphStyle, value: ((value as? NSParagraphStyle) ?? .default).aligned(alignment), range: part)
            }
        default:
            storage.enumerateAttribute(.font, in: range) { value, part, _ in
                guard let font = value as? NSFont else { return }
                storage.addAttribute(.font, value: change.apply(to: font, scale: zoom), range: part)
            }
            if let font = view.typingAttributes[.font] as? NSFont { view.typingAttributes[.font] = change.apply(to: font, scale: zoom) }
        }
        storage.endEditing()
        view.didChangeText()
    }

    func draw(in context: CGContext) {
        context.saveGState()
        context.concatenate(toPage)
        FrameHandle.draw(around: outer, zoom: zoom, in: context, handles: Self.grips)
        FrameHandle.drawKnob(at: stem.knob, from: stem.edge, zoom: zoom, in: context)
        context.restoreGState()
    }

    private static func _baseline(_ view: NSTextView) -> CGFloat {
        guard let manager = view.layoutManager, let container = view.textContainer else { return 0 }
        manager.ensureLayout(for: container)
        guard manager.numberOfGlyphs > 0 else { return (view.typingAttributes[.font] as? NSFont)?.ascender ?? 0 }
        let fragment = manager.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil)
        return view.layoutOrientation == .vertical ? fragment.midY : fragment.minY + manager.location(forGlyphAt: 0).y
    }

    private static func _scaled(_ text: NSAttributedString, by factor: CGFloat) -> NSAttributedString {
        let out = NSMutableAttributedString(attributedString: text)
        let whole = NSRange(location: 0, length: out.length)
        out.enumerateAttribute(.font, in: whole) { value, range, _ in
            if let font = value as? NSFont { out.addAttribute(.font, value: font.withSize(font.pointSize * factor), range: range) }
        }
        out.enumerateAttribute(.paragraphStyle, in: whole) { value, range, _ in
            guard let style = (value as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle else { return }
            style.minimumLineHeight *= factor
            style.maximumLineHeight *= factor
            style.firstLineHeadIndent *= factor
            style.headIndent *= factor
            style.lineSpacing *= factor
            out.addAttribute(.paragraphStyle, value: style, range: range)
        }
        out.enumerateAttribute(.kern, in: whole) { value, range, _ in
            if let kern = value as? CGFloat { out.addAttribute(.kern, value: kern * factor, range: range) }
        }
        return out
    }
}
