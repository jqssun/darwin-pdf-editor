import AppKit
import PDFKit

@MainActor
final class PageAnalysis<Value: Sendable> {
    private final class _Entry {
        let value: Value?

        init(_ value: Value?) {
            self.value = value
        }
    }

    private let table = NSMapTable<PDFPage, _Entry>.weakToStrongObjects()
    private var pending: Set<ObjectIdentifier> = []
    private let compute: @Sendable (Data) -> Value?
    private let changed: (PDFPage) -> Void

    convenience init(_ compute: @escaping @Sendable (CGPDFPage) -> Value?, changed: @escaping (PDFPage) -> Void) {
        self.init(changed: changed) { PageRaster.open($0).flatMap(compute) }
    }

    init(changed: @escaping (PDFPage) -> Void, data compute: @escaping @Sendable (Data) -> Value?) {
        self.compute = compute
        self.changed = changed
    }

    func known(_ page: PDFPage) -> Value?? {
        table.object(forKey: page).map(\.value)
    }

    func value(_ page: PDFPage) -> Value? {
        if let entry = table.object(forKey: page) { return entry.value }
        _request(page)
        return nil
    }

    func set(_ value: Value?, for page: PDFPage) {
        table.setObject(_Entry(value), forKey: page)
        changed(page)
    }

    private func _request(_ page: PDFPage) {
        let id = ObjectIdentifier(page)
        guard !pending.contains(id), let data = page.dataRepresentation else { return }
        pending.insert(id)
        let compute = compute
        Task { [weak self, weak page] in
            let value = await Task.detached(priority: .utility) { compute(data) }.value
            self?.pending.remove(id)
            if let self, let page {
                set(value, for: page)
            }
        }
    }
}

@MainActor
final class ContentTool: PageTool {
    enum Style {
        case crop
        case margins
    }

    let style: Style
    let rects: PageAnalysis<CGRect>
    var fill = NSColor.white.cgColor
    private var gesture: (page: PDFPage, drag: FrameDrag)?

    init(_ style: Style, rects: PageAnalysis<CGRect>) {
        self.style = style
        self.rects = rects
    }

    var cursor: NSCursor {
        .crosshair
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        gesture = nil
        guard let rect = rects.value(hit.page) else { return }
        gesture = FrameDrag(rect, at: hit.point, zoom: hit.zoom).map { (hit.page, $0) }
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {
        guard let gesture, gesture.page === hit.page else { return }
        let crop = hit.page.bounds(for: .cropBox)
        let moved = gesture.drag.frame(at: hit.point)
        let next = if gesture.drag.handle != nil {
            moved.intersection(crop)
        } else {
            moved.offsetBy(
                dx: min(max(moved.minX, crop.minX), crop.maxX - moved.width) - moved.minX,
                dy: min(max(moved.minY, crop.minY), crop.maxY - moved.height) - moved.minY
            )
        }
        guard !next.isNull, next.width > 1, next.height > 1 else { return }
        rects.set(next, for: hit.page)
    }

    func end(_ hit: PageHit, editor: DocumentEditor) {
        gesture = nil
    }

    func draw(on page: PDFPage, zoom: CGFloat, in context: CGContext) {
        guard let rect = rects.value(page) else { return }
        Self.shade(page, outside: rect, color: style == .crop ? Self.dim : fill.copy(alpha: 0.8) ?? fill, in: context)
        FrameHandle.draw(around: rect, zoom: zoom, in: context)
    }

    static let dim = NSColor.black.withAlphaComponent(0.35).cgColor

    static func shade(_ page: PDFPage, outside rect: CGRect, color: CGColor, in context: CGContext) {
        context.saveGState()
        context.addRect(page.bounds(for: .cropBox).union(rect))
        context.addRect(rect)
        context.setFillColor(color)
        context.fillPath(using: .evenOdd)
        context.restoreGState()
    }
}

@MainActor
final class EnhanceTool: PageTool {
    private let pointer: PointerTool
    private let redraw: (PDFPage) -> Void
    private let enhanced = NSHashTable<PDFPage>.weakObjects()
    private(set) var previews: PageAnalysis<EnhancedScan>?
    var settings = EnhanceSettings() {
        didSet {
            guard settings != oldValue else { return }
            let settings = settings
            previews = settings.isValid ? PageAnalysis(changed: redraw) { ScanEnhance.enhance($0, settings: settings) } : nil
            redrawAll()
        }
    }

    var redrawAll: () -> Void = {}

    init(pointer: PointerTool, redraw: @escaping (PDFPage) -> Void) {
        self.pointer = pointer
        self.redraw = redraw
    }

    var cursor: NSCursor {
        pointer.cursor
    }

    func done(_ pages: [PDFPage]) {
        pages.forEach { enhanced.add($0) }
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        pointer.begin(hit, editor: editor)
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {
        pointer.drag(hit, editor: editor)
    }

    func end(_ hit: PageHit, editor: DocumentEditor) {
        pointer.end(hit, editor: editor)
    }

    func key(_ event: NSEvent, editor: DocumentEditor) -> Bool {
        pointer.key(event, editor: editor)
    }

    func deactivate(editor: DocumentEditor) {
        pointer.deactivate(editor: editor)
    }

    func drawUnder(on page: PDFPage, zoom: CGFloat, in context: CGContext) {
        guard !enhanced.contains(page), let scan = previews?.value(page) else { return }
        context.saveGState()
        context.concatenate(scan.ctm)
        context.interpolationQuality = .high
        context.draw(scan.image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        context.restoreGState()
        if let box = scan.box {
            ContentTool.shade(page, outside: box, color: ContentTool.dim, in: context)
        }
    }

    func draw(on page: PDFPage, zoom: CGFloat, in context: CGContext) {
        pointer.draw(on: page, zoom: zoom, in: context)
    }
}

@MainActor
final class SplitTool: PageTool {
    let cuts: PageAnalysis<CGFloat>
    private var dragging: PDFPage?

    init(cuts: PageAnalysis<CGFloat>) {
        self.cuts = cuts
    }

    var cursor: NSCursor {
        .resizeLeftRight
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        dragging = nil
        let size = hit.page.displaySize
        let x = PageGeometry(page: hit.page, zoom: 1).viewPoint(hit.point).x
        let cut = cuts.value(hit.page)
        if hit.event.clickCount == 2 {
            cuts.set(cut == nil ? size.width / 2 : nil, for: hit.page)
        } else if let cut, abs(cut - x) <= 8 / hit.zoom {
            dragging = hit.page
        }
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {
        guard let dragging, dragging === hit.page else { return }
        let width = hit.page.displaySize.width
        cuts.set(min(max(PageGeometry(page: hit.page, zoom: 1).viewPoint(hit.point).x, width * 0.05), width * 0.95), for: hit.page)
    }

    func end(_ hit: PageHit, editor: DocumentEditor) {
        dragging = nil
    }

    func draw(on page: PDFPage, zoom: CGFloat, in context: CGContext) {
        guard let cut = cuts.value(page) else { return }
        let geometry = PageGeometry(page: page, zoom: 1)
        context.saveGState()
        context.setStrokeColor(NSColor.controlAccentColor.cgColor)
        context.setLineWidth(2 / zoom)
        context.setLineDash(phase: 0, lengths: [6 / zoom, 4 / zoom])
        context.move(to: geometry.pagePoint(CGPoint(x: cut, y: 0)))
        context.addLine(to: geometry.pagePoint(CGPoint(x: cut, y: page.displaySize.height)))
        context.strokePath()
        context.restoreGState()
    }
}

@MainActor
final class RecognizeTool: PageTool {
    weak var session: ScanSession?
    private let pointer: PointerTool
    private let texts = NSMapTable<PDFPage, NSNumber>.weakToStrongObjects()
    private var pressed = false

    init(pointer: PointerTool) {
        self.pointer = pointer
    }

    var cursor: NSCursor {
        pointer.cursor
    }

    func hasText(_ page: PDFPage) -> Bool {
        if let known = texts.object(forKey: page) { return known.boolValue }
        let found = !(page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        texts.setObject(NSNumber(value: found), forKey: page)
        return found
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        let geometry = PageGeometry(page: hit.page, zoom: hit.zoom)
        pressed = !hasText(hit.page) && session?.job == nil && _layout(hit.page, zoom: hit.zoom).button
            .contains(geometry.viewPoint(hit.point))
        if pressed {
            session?.run(.recognize, pages: [hit.page])
        } else {
            pointer.begin(hit, editor: editor)
        }
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {
        if !pressed { pointer.drag(hit, editor: editor) }
    }

    func end(_ hit: PageHit, editor: DocumentEditor) {
        if !pressed { pointer.end(hit, editor: editor) }
        pressed = false
    }

    func key(_ event: NSEvent, editor: DocumentEditor) -> Bool {
        pointer.key(event, editor: editor)
    }

    func deactivate(editor: DocumentEditor) {
        pointer.deactivate(editor: editor)
    }

    func draw(on page: PDFPage, zoom: CGFloat, in context: CGContext) {
        pointer.draw(on: page, zoom: zoom, in: context)
        guard !hasText(page), session?.job == nil else { return }
        let layout = _layout(page, zoom: zoom)
        context.saveGState()
        context.concatenate(PageGeometry(page: page, zoom: zoom).toView.inverted())
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        NSColor.windowBackgroundColor.withAlphaComponent(0.92).setFill()
        NSBezierPath(roundedRect: layout.box, xRadius: 10, yRadius: 10).fill()
        _text(String(localized: "There is no selectable text on this page"), color: .labelColor)
            .draw(in: CGRect(x: layout.box.minX + 12, y: layout.box.minY + 14, width: layout.box.width - 24, height: 20))
        NSColor.controlAccentColor.setFill()
        NSBezierPath(roundedRect: layout.button, xRadius: 6, yRadius: 6).fill()
        _text(String(localized: "Recognize"), color: .white)
            .draw(in: layout.button.insetBy(dx: 4, dy: 5))
        NSGraphicsContext.restoreGraphicsState()
        context.restoreGState()
    }

    private func _layout(_ page: PDFPage, zoom: CGFloat) -> (box: CGRect, button: CGRect) {
        let size = page.displaySize
        let width = min(320, size.width * zoom - 24)
        let frame = CGRect(x: (size.width * zoom - width) / 2, y: (size.height * zoom - 84) / 2, width: width, height: 84)
        return (frame, CGRect(x: frame.midX - 55, y: frame.maxY - 38, width: 110, height: 26))
    }

    private func _text(_ string: String, color: NSColor) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        return NSAttributedString(
            string: string,
            attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: color, .paragraphStyle: style]
        )
    }
}
