import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

struct PageCache<Value> {
    private var entries: [Page: (look: [PDFValue?], value: Value)] = [:]

    subscript(page: Page) -> Value? {
        get { entries[page].flatMap { $0.look == Self.look(page) ? $0.value : nil } }
        set { entries[page] = newValue.map { (Self.look(page), $0) } }
    }

    mutating func set(_ value: Value, for page: Page, look: [PDFValue?]) {
        entries[page] = (look, value)
    }

    static func look(_ page: Page) -> [PDFValue?] {
        ["Contents", "Resources", "MediaBox", "CropBox", "Rotate"].map(page.attribute)
    }
}

@MainActor
final class PageAnalysis<Value: Sendable> {
    private var cache = PageCache<Value?>()
    private var pending: Set<Page> = []
    private let compute: @Sendable (Data) -> Value?
    private let changed: (Page) -> Void

    convenience init(_ compute: @escaping @Sendable (CGPDFPage) -> Value?, changed: @escaping (Page) -> Void) {
        self.init(changed: changed) { PageRaster.open($0).flatMap(compute) }
    }

    init(changed: @escaping (Page) -> Void, data compute: @escaping @Sendable (Data) -> Value?) {
        self.compute = compute
        self.changed = changed
    }

    func known(_ page: Page) -> Value?? {
        cache[page]
    }

    func value(_ page: Page) -> Value? {
        if let known = cache[page] { return known }
        _request(page)
        return nil
    }

    func set(_ value: Value?, for page: Page) {
        cache[page] = .some(value)
        changed(page)
    }

    private func _request(_ page: Page) {
        guard pending.insert(page).inserted else { return }
        let data = page.standalone(), look = PageCache<Value?>.look(page), compute = compute
        Task { [weak self] in
            let value = await Task.detached(priority: .utility) { compute(data) }.value
            guard let self else { return }
            pending.remove(page)
            cache.set(value, for: page, look: look)
            changed(page)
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
    var fill = PlatformColor.white.cgColor
    private var gesture: (page: Page, drag: FrameDrag)?

    init(_ style: Style, rects: PageAnalysis<CGRect>) {
        self.style = style
        self.rects = rects
    }

    var cursor: Cursor {
        .crosshair
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        gesture = nil
        guard let rect = rects.value(hit.page) else { return }
        gesture = FrameDrag(rect, at: hit.point, zoom: hit.zoom).map { (hit.page, $0) }
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {
        guard let gesture, gesture.page == hit.page else { return }
        let crop = hit.page.cropBox
        let moved = gesture.drag.frame(at: hit.point)
        let next = gesture.drag.handle != nil ? moved.intersection(crop) : moved.clamped(in: crop)
        guard !next.isNull, next.width > 1, next.height > 1 else { return }
        rects.set(next, for: hit.page)
    }

    func end(_ hit: PageHit, editor: DocumentEditor) {
        gesture = nil
    }

    func draws(_ layer: ToolLayer, on page: Page) -> Bool {
        layer == .decor && rects.value(page) != nil
    }

    func draw(on page: Page, zoom: CGFloat, in context: CGContext) {
        guard let rect = rects.value(page) else { return }
        context.fill(
            page.cropBox.union(rect),
            outside: rect,
            color: style == .crop ? Self.dim : fill.copy(alpha: 0.8) ?? fill
        )
        FrameHandle.draw(around: rect, zoom: zoom, in: context)
    }

    static let dim = PlatformColor.black.withAlphaComponent(0.35).cgColor
}

@MainActor
final class EnhanceTool: PointerBacked {
    let pointer: PointerTool
    private let redraw: (Page) -> Void
    private var enhanced = PageCache<Bool>()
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

    init(pointer: PointerTool, redraw: @escaping (Page) -> Void) {
        self.pointer = pointer
        self.redraw = redraw
    }

    func done(_ results: PageJob<ScanOutcome>.Results) {
        for case let (page, .success(.scan)) in results {
            enhanced[page] = true
        }
    }

    func draws(_ layer: ToolLayer, on page: Page) -> Bool {
        layer == .under ? enhanced[page] == nil && previews?.value(page) != nil : pointer.draws(layer, on: page)
    }

    func drawUnder(on page: Page, zoom: CGFloat, in context: CGContext) {
        guard enhanced[page] == nil, let scan = previews?.value(page) else { return }
        if let picture = scan.picture {
            context.saveGState()
            context.concatenate(picture.ctm)
            context.interpolationQuality = .high
            context.draw(picture.image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            context.restoreGState()
        }
        if let box = scan.box {
            context.fill(page.cropBox.union(box), outside: box, color: ContentTool.dim)
        }
    }
}

enum PageText {
    case empty, recognized, digital
}

@MainActor
final class RecognizeTool: PointerBacked {
    weak var scan: ScanEngine?
    let pointer: PointerTool
    private var texts = PageCache<PageText>()

    init(pointer: PointerTool) {
        self.pointer = pointer
    }

    func text(of page: Page) -> PageText {
        if let known = texts[page] { return known }
        guard let editor = scan?.editor, let index = page.index else { return .empty }
        let selectable = !(editor.textPage(at: index)?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let found: PageText = !selectable ? .empty : (try? PageContent(page: page))?.textLayer.isEmpty == false ? .recognized : .digital
        texts[page] = found
        return found
    }

    func accessory(for page: Page, current: PlatformView?) -> PlatformView? {
        guard let scan, scan.job == nil, text(of: page) == .empty else { return nil }
        if let current { return current }
        let panel = HostingView(rootView: RecognizePanel { [weak scan] in
            scan?.run(.recognize, pages: [page])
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
