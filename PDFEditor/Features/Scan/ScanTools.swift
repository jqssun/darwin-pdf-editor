import AppKit
import PDFKit
import SwiftUI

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
        let next = gesture.drag.handle != nil ? moved.intersection(crop) : moved.clamped(in: crop)
        guard !next.isNull, next.width > 1, next.height > 1 else { return }
        rects.set(next, for: hit.page)
    }

    func end(_ hit: PageHit, editor: DocumentEditor) {
        gesture = nil
    }

    func draw(on page: PDFPage, zoom: CGFloat, in context: CGContext) {
        guard let rect = rects.value(page) else { return }
        context.fill(
            page.bounds(for: .cropBox).union(rect),
            outside: rect,
            color: style == .crop ? Self.dim : fill.copy(alpha: 0.8) ?? fill
        )
        FrameHandle.draw(around: rect, zoom: zoom, in: context)
    }

    static let dim = NSColor.black.withAlphaComponent(0.35).cgColor
}

@MainActor
final class EnhanceTool: PointerBacked {
    let pointer: PointerTool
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

    func done(_ pages: [PDFPage]) {
        pages.forEach { enhanced.add($0) }
    }

    func drawUnder(on page: PDFPage, zoom: CGFloat, in context: CGContext) {
        guard !enhanced.contains(page), let scan = previews?.value(page) else { return }
        context.saveGState()
        context.concatenate(scan.ctm)
        context.interpolationQuality = .high
        context.draw(scan.image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        context.restoreGState()
        if let box = scan.box {
            context.fill(page.bounds(for: .cropBox).union(box), outside: box, color: ContentTool.dim)
        }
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
final class RecognizeTool: PointerBacked {
    weak var session: ScanSession?
    let pointer: PointerTool
    private let texts = NSMapTable<PDFPage, NSNumber>.weakToStrongObjects()

    init(pointer: PointerTool) {
        self.pointer = pointer
    }

    func hasText(_ page: PDFPage) -> Bool {
        if let known = texts.object(forKey: page) { return known.boolValue }
        let found = !(page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        texts.setObject(NSNumber(value: found), forKey: page)
        return found
    }

    func accessory(for page: PDFPage, current: NSView?) -> NSView? {
        guard let session, session.job == nil, !hasText(page) else { return nil }
        if let current { return current }
        let panel = NSHostingView(rootView: RecognizePanel { [weak session, weak page] in
            if let page { session?.run(.recognize, pages: [page]) }
        })
        panel.translatesAutoresizingMaskIntoConstraints = false
        let canvas = EditCanvas()
        canvas.addSubview(panel)
        NSLayoutConstraint.activate([
            panel.centerXAnchor.constraint(equalTo: canvas.centerXAnchor),
            panel.centerYAnchor.constraint(equalTo: canvas.centerYAnchor),
            panel.widthAnchor.constraint(lessThanOrEqualTo: canvas.widthAnchor, constant: -24)
        ])
        return canvas
    }
}

private struct RecognizePanel: View {
    let run: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Text("There is no selectable text on this page")
            Button("Recognize", action: run)
                .buttonStyle(.borderedProminent)
        }
        .padding(14)
        .background(.regularMaterial, in: .rect(cornerRadius: 10))
    }
}
