#if os(iOS)
import PDFKit
import UIKit

@MainActor
final class TouchSelection {
    private struct Caret: Comparable {
        let page: Int
        let index: Int

        static func < (a: Caret, b: Caret) -> Bool {
            (a.page, a.index) < (b.page, b.index)
        }
    }

    var touching = false {
        didSet { if touching != oldValue { place() } }
    }

    private weak var view: DocumentView?
    private let top = _Mark(top: true)
    private let bottom = _Mark(top: false)
    private var moving: Bool?
    private var detects = false
    private var anchor: (page: Int, range: NSRange, rect: CGRect)?
    private var applying = false

    func attach(_ view: DocumentView) {
        self.view = view
    }

    func handle(at point: CGPoint) -> Bool? {
        guard touching, let ends = _ends else { return nil }
        let rects = [(false, _caret(ends.start, end: false)), (true, _caret(ends.end, end: true))]
        for slack in [10, 20] as [CGFloat] {
            for case let (end, rect?) in rects where rect.insetBy(dx: -slack, dy: -slack).contains(point) {
                return end
            }
        }
        return nil
    }

    func selectWord(_ word: PDFSelection) {
        guard let editor = view?.editor else { return }
        _apply { editor.selectTool.select(word, editor: editor) }
        moving = nil
        detects = true
        guard let ends = _ends, ends.start.page == ends.end.page,
              let start = _caret(ends.start, end: false), let end = _caret(ends.end, end: true) else { return }
        anchor = (ends.start.page, NSRange(location: ends.start.index, length: ends.end.index - ends.start.index), start.union(end))
    }

    func grab(end: Bool) {
        moving = end
        detects = false
    }

    func move(to event: PointerEvent) {
        guard let view, let hit = view.hit(event), let ends = _ends, let layout = _layout(hit.index) else { return }
        let spot = event.location
        if moving == nil, detects, let start = _caret(ends.start, end: false), let end = _caret(ends.end, end: true) {
            if spot.x > end.maxX || spot.y > end.maxY {
                moving = true
            } else if spot.x < start.minX || spot.y < start.minY {
                moving = false
            }
        }
        guard let moving else { return }
        if let anchor, hit.index == (moving ? ends.start.page : ends.end.page), anchor.rect.contains(spot) {
            self.moving = nil
            detects = true
            return _set(Caret(page: anchor.page, index: anchor.range.location), Caret(page: anchor.page, index: NSMaxRange(anchor.range)))
        }
        let point = TextLayout.flip(hit.point)
        if moving {
            guard let index = layout.end(at: point) else { return }
            let next = Caret(page: hit.index, index: index)
            if ends.start < next { return _set(ends.start, next) }
            guard let index = layout.start(at: point) else { return }
            let fixed = anchor.map { Caret(page: $0.page, index: NSMaxRange($0.range)) } ?? Caret(page: ends.start.page, index: ends.start.index + 1)
            let flipped = Caret(page: hit.index, index: index)
            guard flipped < fixed else { return }
            self.moving = false
            _set(flipped, fixed)
        } else {
            guard let index = layout.start(at: point) else { return }
            let next = Caret(page: hit.index, index: index)
            if next < ends.end { return _set(next, ends.end) }
            guard let index = layout.end(at: point) else { return }
            let fixed = anchor.map { Caret(page: $0.page, index: $0.range.location) } ?? Caret(page: ends.end.page, index: ends.end.index - 1)
            let flipped = Caret(page: hit.index, index: index)
            guard fixed < flipped else { return }
            self.moving = true
            _set(fixed, flipped)
        }
    }

    func finish() {
        moving = nil
        detects = false
        anchor = nil
    }

    func changed() {
        if !applying { anchor = nil }
        place()
    }

    func hide() {
        top.isHidden = true
        bottom.isHidden = true
    }

    func place() {
        guard let view else { return }
        guard touching, let ends = _ends,
              let low = _layout(ends.start.page)?.caret(ends.start.index, end: false),
              let high = _layout(ends.end.page)?.caret(ends.end.index, end: true)
        else {
            [top, bottom].forEach(view.unhost)
            return
        }
        view.host(top, over: TextLayout.flip(low), page: ends.start.page)
        view.host(bottom, over: TextLayout.flip(high), page: ends.end.page)
    }

    func menuRect() -> CGRect? {
        guard let view, let editor = view.editor, let selection = editor.selectTool.selection else { return nil }
        let rect = selection.indices.filter { view.visibleRect(on: $0) != nil }.reduce(CGRect.null) { all, index in
            let rects = editor.doc.page(at: index).map(editor.selectTool.rects(on:)) ?? []
            return rects.compactMap { view.viewRect($0, page: index) }.reduce(all) { $0.union($1) }
        }.intersection(view.seen)
        return rect.isNull ? nil : rect.insetBy(dx: 0, dy: -_Mark.size.height / 2)
    }

    private var _ends: (start: Caret, end: Caret)? {
        guard let spans = view?.editor?.selectTool.selection?.spans, let first = spans.keys.min(), let last = spans.keys.max(),
              let low = spans[first]?.map(\.location).min(), let high = spans[last]?.map(NSMaxRange).max() else { return nil }
        return (Caret(page: first, index: low), Caret(page: last, index: high))
    }

    private func _caret(_ caret: Caret, end: Bool) -> CGRect? {
        guard let view, let rect = _layout(caret.page)?.caret(caret.index, end: end) else { return nil }
        return view.viewRect(TextLayout.flip(rect), page: caret.page)
    }

    private func _layout(_ index: Int) -> TextLayout? {
        guard let editor = view?.editor, let text = editor.textPage(at: index), let page = editor.doc.page(at: index) else { return nil }
        return editor.selectTool.layout(text, page: page)
    }

    private func _set(_ low: Caret, _ high: Caret) {
        guard let editor = view?.editor else { return }
        let parts = (low.page ... high.page).compactMap { index -> PDFSelection? in
            guard let page = editor.textPage(at: index) else { return nil }
            let from = index == low.page ? low.index : 0
            let to = index == high.page ? high.index : page.numberOfCharacters
            return to > from ? page.selection(for: NSRange(location: from, length: to - from)) : nil
        }
        parts.dropFirst().forEach { parts[0].add($0) }
        _apply { editor.selectTool.select(parts.first, editor: editor) }
    }

    private func _apply(_ change: () -> Void) {
        applying = true
        change()
        applying = false
    }
}

private final class _Mark: UIView {
    static let size = CGSize(width: 11, height: 23)

    private let top: Bool
    private let shape = CAShapeLayer()

    init(top: Bool) {
        self.top = top
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        let path = CGMutablePath()
        path.addEllipse(in: CGRect(x: 0, y: top ? 0 : 12, width: 11, height: 11))
        path.addRect(CGRect(x: 13 / 3, y: top ? 11 : 0, width: 7 / 3, height: 12))
        shape.path = path
        shape.fillColor = UIColor(red: 47 / 255, green: 165 / 255, blue: 1, alpha: 1).cgColor
        shape.bounds = CGRect(origin: .zero, size: Self.size)
        shape.actions = ["position": NSNull()]
        layer.addSublayer(shape)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        shape.position = top ? .zero : CGPoint(x: bounds.width, y: bounds.height)
    }
}
#endif
