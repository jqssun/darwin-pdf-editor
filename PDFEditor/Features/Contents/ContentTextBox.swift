#if os(macOS)
import AppKit
#else
import UIKit
#endif

@MainActor
final class ContentTextBox {
    static let grips: [FrameHandle] = [.minXMidY, .maxXMidY]

    let index: Int
    let page: Page
    let content: PageContent
    let block: ContentTextBlock?
    var zoom: CGFloat
    let flow = ContentTextFlow()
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
        reflow()
        _adopt(typing.scaled(by: zoom))
        canvas.addSubview(view)
        guard let block else { return }
        flow.anchor(block, in: &self.place, zoom: zoom)
    }

    var view: ContentTextFlow.View {
        flow.view
    }

    var storage: NSTextStorage {
        flow.storage
    }

    var text: NSAttributedString {
        storage.scaled(by: 1 / zoom)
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

    var resizeCursor: Cursor {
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
        _index(at: view.convert(PageGeometry(page: page, zoom: zoom).viewPoint(point), from: canvas))
    }

    func reflow() {
        flow.reflow(width: place.width.map { $0 * zoom }, vertical: place.vertical)
    }

    func focus(_ caret: Int?) {
        focused = caret != nil
        guard let caret else {
            canvas.superview?.takeFocus()
            return
        }
        view.takeFocus()
        selection = NSRange(location: min(caret, string.utf16.count), length: 0)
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
        flow.manager.ensureLayout(for: flow.container)
        let used = flow.manager.usedRect(for: flow.container).union(flow.manager.extraLineFragmentRect)
        let height = max(used.height, 4) / zoom
        let reading = CGRect(x: place.left, y: place.top - height, width: place.width ?? max(used.width + 4, 8) / zoom, height: height)
        let middle = PageGeometry(page: page, zoom: zoom).viewPoint(CGPoint(x: reading.midX, y: reading.midY).applying(toPage))
        let vertical = place.vertical && Self.verticalLayout
        let upright = axis(vertical ? place.angle + .pi / 2 : place.angle)
        let size = vertical
            ? CGSize(width: reading.height * zoom, height: reading.width * zoom)
            : CGSize(width: reading.width * zoom, height: reading.height * zoom)
        _place(
            CGRect(x: middle.x - size.width / 2, y: middle.y - size.height / 2, width: size.width, height: size.height),
            angle: atan2(upright.height, upright.width)
        )
        guard reading != frame else { return false }
        frame = reading
        return true
    }

    var style: ContentTextStyle? {
        let location = min(selection.location, max(0, storage.length - 1))
        let attributes = storage.length > 0 ? storage.attributes(at: location, effectiveRange: nil) : view.typingAttributes
        guard let font = attributes[.font] as? PlatformFont else { return nil }
        return ContentTextStyle(
            font: font.withSize(font.pointSize / zoom),
            color: attributes[.foregroundColor] as? PlatformColor ?? .black,
            alignment: (attributes[.paragraphStyle] as? NSParagraphStyle)?.resolvedAlignment ?? .left
        )
    }

    func apply(_ change: ContentTextChange) {
        var range = selection
        if range.length == 0 || { if case .alignment = change { true } else { false } }() {
            range = NSRange(location: 0, length: storage.length)
        }
        _restyle(range) {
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
                    guard let font = value as? PlatformFont else { return }
                    storage.addAttribute(.font, value: change.apply(to: font, scale: zoom), range: part)
                }
                if let font = view.typingAttributes[.font] as? PlatformFont {
                    view.typingAttributes[.font] = change.apply(to: font, scale: zoom)
                }
            }
            storage.endEditing()
        }
    }

    func draw(in context: CGContext) {
        context.saveGState()
        context.concatenate(toPage)
        FrameHandle.draw(around: outer, zoom: zoom, in: context, handles: Self.grips)
        FrameHandle.drawKnob(at: stem.knob, from: stem.edge, zoom: zoom, in: context)
        context.restoreGState()
    }
}
