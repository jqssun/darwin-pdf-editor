import Combine
#if os(macOS)
import AppKit
#else
import UIKit
#endif

@MainActor
final class MarqueeTool: PageTool, ObservableObject {
    private enum Gesture {
        case press(Int, CGPoint)
        case inside(CGPoint)
        case create(Int, CGPoint)
        case resize(CGRect, FrameHandle)
        case move(CGRect, CGPoint)
    }

    private static let order: [FrameHandle] = [.minXMinY, .midXMinY, .maxXMinY, .minXMidY, .maxXMidY, .minXMaxY, .midXMaxY, .maxXMaxY]
    private static let unit = CGRect(x: -1, y: -1, width: 2, height: 2)
    static let margin = 6 / PageLayout.minZoom

    @Published private(set) var rect: CGRect?
    @Published private(set) var page: Int?
    let began = PassthroughSubject<Void, Never>()
    private(set) var showsHandles = true
    private(set) weak var editor: DocumentEditor?
    private var gesture: Gesture?
    private var handle: FrameHandle?
    private var panning = false
    private lazy var overlay = MarqueeView(tool: self)
    private var changes: AnyCancellable?

    init(editor: DocumentEditor) {
        self.editor = editor
        changes = editor.contentChanged.sink { [weak self] in self?.set(nil, on: nil) }
    }

    var cursor: Cursor {
        .crosshair
    }

    var area: (page: Int, rect: CGRect)? {
        guard let page, let rect, rect.width > 0, rect.height > 0 else { return nil }
        return (page, rect)
    }

    func set(_ rect: CGRect?, on page: Int?) {
        self.rect = rect
        self.page = page
        guard let rect, let page, let host = editor?.host else {
            editor?.host?.unhost(overlay)
            overlay.animate(false)
            return
        }
        host.host(overlay, over: rect.insetBy(dx: -Self.margin, dy: -Self.margin), page: page)
        overlay.animate(true)
        overlay.needsDisplay = true
    }

    func hover(_ hit: PageHit?, editor: DocumentEditor) -> Cursor? {
        if case .move = gesture { return .closedHand }
        if let handle { return Self.cursor(for: handle) }
        guard let hit else { return nil }
        if let point = _point(hit, editor: editor) {
            if let found = _handle(at: point, zoom: hit.zoom) { return Self.cursor(for: found) }
            if rect?.contains(point) == true { return hit.event.isPressed ? .closedHand : .openHand }
        }
        return Self._area(hit)
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        panning = false
        if let rect, let point = _point(hit, editor: editor) {
            if let found = _handle(at: point, zoom: hit.zoom) {
                gesture = .resize(rect, found)
                handle = found
                return
            }
            if rect.contains(point) {
                gesture = .inside(point)
                return
            }
        }
        gesture = .press(hit.index, hit.point)
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {
        guard let gesture else { return }
        if !panning {
            panning = true
            editor.pointer.deactivate(editor: editor)
            began.send()
        }
        switch gesture {
        case let .press(index, start):
            showsHandles = false
            self.gesture = .create(index, start)
            drag(hit, editor: editor)
        case let .inside(start):
            guard let rect else { return }
            self.gesture = .move(rect, start)
            drag(hit, editor: editor)
        case let .create(index, start):
            let point = editor.host?.point(of: hit.event, on: index) ?? hit.point
            let next = Self._resize(
                CGRect(origin: start, size: .zero),
                by: .maxXMinY,
                to: point,
                around: start,
                flags: hit.event.modifierFlags
            )
            handle = next.handle
            set(next.rect, on: index)
        case let .resize(original, grip):
            guard let point = _point(hit, editor: editor) else { return }
            let center = CGPoint(x: original.midX, y: original.midY)
            let next = Self._resize(original, by: grip, to: point, around: center, flags: hit.event.modifierFlags)
            handle = next.handle
            set(next.rect, on: page)
        case let .move(original, start):
            guard let point = _point(hit, editor: editor), let index = page, let box = editor.doc.page(at: index)?.cropBox else { return }
            let moved = original.offsetBy(dx: point.x - start.x, dy: point.y - start.y)
            let origin = CGPoint(
                x: min(max(moved.minX, box.minX - moved.width), box.maxX),
                y: min(max(moved.minY, box.minY - moved.height), box.maxY)
            )
            set(CGRect(origin: origin, size: moved.size), on: index)
        }
    }

    func end(_ hit: PageHit, editor: DocumentEditor) {
        let finished = gesture
        gesture = nil
        handle = nil
        switch finished {
        case .press:
            set(nil, on: nil)
        case .create, .resize, .move:
            showsHandles = true
            if area == nil { set(nil, on: nil) } else { set(rect, on: page) }
        case .inside, nil:
            break
        }
    }

    func deactivate(editor: DocumentEditor) {
        gesture = nil
        handle = nil
        set(nil, on: nil)
    }

    func draws(_ layer: ToolLayer, on page: Page) -> Bool {
        layer == .marks && editor?.selectTool.draws(.marks, on: page) == true
    }

    func drawMarks(on page: Page, zoom: CGFloat, active: Bool, in context: CGContext) {
        editor?.selectTool.drawMarks(on: page, zoom: zoom, active: active, in: context)
    }

    func command(_ key: KeyCommand, editor: DocumentEditor) -> Bool {
        guard let area, let step = key.nudge, let page = editor.doc.page(at: area.page) else { return false }
        let (h, v) = (step.dx, step.dy)
        let move = switch page.rotation {
        case 90: CGVector(dx: -v, dy: h)
        case 180: CGVector(dx: -h, dy: -v)
        case 270: CGVector(dx: v, dy: -h)
        default: step
        }
        set(area.rect.offsetBy(dx: move.dx, dy: move.dy), on: area.page)
        return true
    }

    func can(_ command: PageCommand, editor: DocumentEditor) -> Bool {
        switch command {
        case .copy: editor.selectTool.selection == nil && editor.pointer.selection.isEmpty
        case .selectAll: true
        case .cut, .paste, .pasteAndMatchStyle, .duplicate, .delete: false
        }
    }

    func perform(_ command: PageCommand, editor: DocumentEditor) {
        switch command {
        case .copy:
            guard let index = page ?? editor.host?.currentPage, let page = editor.doc.page(at: index) else { return }
            Clipboard.general.write(pages: Doc.extracted([page], crop: rect), image: .tiff)
        case .selectAll:
            editor.selectTool.selectAll(editor: editor)
        case .cut, .paste, .pasteAndMatchStyle, .duplicate, .delete:
            break
        }
    }

    func handles(on frame: CGRect) -> [CGPoint] {
        Self.order.map { $0.point(on: frame) }
    }

    private func _point(_ hit: PageHit, editor: DocumentEditor) -> CGPoint? {
        guard let page else { return nil }
        return editor.host?.point(of: hit.event, on: page)
    }

    private func _handle(at point: CGPoint, zoom: CGFloat) -> FrameHandle? {
        guard let rect, showsHandles else { return nil }
        let half = 4.5 / zoom
        return Self.order.first {
            let spot = $0.point(on: rect)
            return abs(spot.x - point.x) <= half && abs(spot.y - point.y) <= half
        }
    }

    private static func _resize(
        _ frame: CGRect,
        by handle: FrameHandle,
        to point: CGPoint,
        around center: CGPoint,
        flags: KeyModifiers
    ) -> (rect: CGRect, handle: FrameHandle) {
        let side = handle.point(on: unit)
        let anchor = handle.opposite(in: frame)
        var dx = point.x - anchor.x
        var dy = point.y - anchor.y
        let square = flags.contains(.shift)
        if square, side.x != 0, side.y != 0 {
            let length = max(abs(dx), abs(dy))
            dx = dx < 0 ? -length : length
            dy = dy < 0 ? -length : length
        }
        var rect = CGRect(
            x: side.x == 0 ? frame.minX : min(anchor.x, anchor.x + dx),
            y: side.y == 0 ? frame.minY : min(anchor.y, anchor.y + dy),
            width: side.x == 0 ? frame.width : abs(dx),
            height: side.y == 0 ? frame.height : abs(dy)
        )
        if square, side.y == 0 {
            rect = CGRect(x: rect.minX, y: frame.midY - rect.width / 2, width: rect.width, height: rect.width)
        } else if square, side.x == 0 {
            rect = CGRect(x: frame.midX - rect.height / 2, y: rect.minY, width: rect.height, height: rect.height)
        }
        if flags.contains(.option) {
            rect.origin = CGPoint(x: center.x - rect.width / 2, y: center.y - rect.height / 2)
        }
        let flipped = CGPoint(x: side.x == 0 ? 0 : dx < 0 ? -1 : 1, y: side.y == 0 ? 0 : dy < 0 ? -1 : 1)
        return (rect, FrameHandle.allCases.first { $0.point(on: unit) == flipped } ?? handle)
    }

    private static func _area(_ hit: PageHit) -> Cursor {
        guard let top = AnnotationHit.top(at: hit) else { return .crosshair }
        switch top.subtype {
        case "Link": return .pointingHand
        case "Text": return hit.event.isPressed ? .closedHand : .openHand
        case "Popup": return .arrow
        default: return .crosshair
        }
    }

    private static func cursor(for handle: FrameHandle) -> Cursor {
        switch handle {
        case .minXMaxY, .maxXMinY, .maxXMaxY, .minXMinY: _diagonal(handle)
        case .midXMaxY, .midXMinY: .resizeUpDown
        case .minXMidY, .maxXMidY: .resizeLeftRight
        }
    }

    #if os(macOS)
    private static func _diagonal(_ handle: FrameHandle) -> Cursor {
        handle == .minXMaxY || handle == .maxXMinY ? .diagonal135 : .diagonal45
    }
    #else
    private static func _diagonal(_ handle: FrameHandle) -> Cursor {
        let side = handle.point(on: unit)
        return .resize(along: CGVector(dx: side.x, dy: -side.y))
    }
    #endif
}

private final class MarqueeView: LayerView {
    private weak var tool: MarqueeTool?
    private var counter: CGFloat = 0
    private var timer: Timer?
    private var marching = false
    private var visibility: AnyCancellable?

    init(tool: MarqueeTool) {
        self.tool = tool
        super.init(frame: .zero)
        #if os(macOS)
        layerContentsRedrawPolicy = .duringViewResize
        #else
        contentMode = .redraw
        #endif
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    private static func _gray(_ white: CGFloat) -> CGColor {
        #if os(macOS)
        NSColor(deviceWhite: white, alpha: 0.5).cgColor
        #else
        UIColor(white: white, alpha: 0.5).cgColor
        #endif
    }

    func animate(_ on: Bool) {
        marching = on
        _sync()
    }

    #if os(macOS)
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        _watch(window, [NSWindow.didChangeOcclusionStateNotification])
    }
    #else
    override func didMoveToWindow() {
        super.didMoveToWindow()
        _watch(window?.windowScene, [UIScene.didEnterBackgroundNotification, UIScene.willEnterForegroundNotification, UIScene.didActivateNotification])
    }
    #endif

    private func _watch(_ owner: AnyObject?, _ names: [Notification.Name]) {
        visibility = owner.map { owner in
            Publishers.MergeMany(names.map { NotificationCenter.default.publisher(for: $0, object: owner) })
                .sink { [weak self] _ in self?._sync() }
        }
        _sync()
    }

    private func _sync() {
        let on = marching && isOnScreen
        guard on != (timer != nil) else { return }
        timer?.invalidate()
        timer = nil
        guard on else { return }
        let timer = Timer(timeInterval: 1.0 / 15, repeats: true) { [weak self] timer in
            guard self != nil else { return timer.invalidate() }
            MainActor.assumeIsolated { self?._march() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func _march() {
        counter = counter + 1 > 8 ? 0 : counter + 1
        needsDisplay = true
    }

    override func draw(_ dirtyRect: CGRect) {
        guard let tool, let rect = tool.rect, let index = tool.page, let editor = tool.editor, let page = editor.doc.page(at: index),
              let zoom = editor.host?.zoom, let context = CGContext.current else { return }
        let geometry = PageGeometry(page: page, zoom: zoom)
        let origin = geometry.viewRect(rect.insetBy(dx: -MarqueeTool.margin, dy: -MarqueeTool.margin)).origin
        let local = { (rect: CGRect) in geometry.viewRect(rect).offsetBy(dx: -origin.x, dy: -origin.y) }
        let marquee = local(rect)
        let box = local(page.cropBox).insetBy(dx: 1, dy: 1)
        context.saveGState()
        context.setShouldAntialias(false)
        context.setLineWidth(abs(context.convertToUserSpace(CGSize(width: 1, height: 1)).width))
        if !local(page.cropBox).contains(marquee) {
            context.saveGState()
            context.addRect(bounds)
            context.addRect(local(page.cropBox))
            context.clip(using: .evenOdd)
            for (white, phase) in [(0.5, 4.0), (0.75, 0.0)] {
                context.setStrokeColor(Self._gray(white))
                context.setLineDash(phase: phase, lengths: [4, 4])
                context.stroke(Self._snap(marquee, in: context))
            }
            context.restoreGState()
        }
        let inside = marquee.intersection(box)
        if !inside.isNull {
            let ants = Self._snap(inside, in: context)
            context.setStrokeColor(PlatformColor.white.cgColor)
            context.stroke(ants)
            context.setStrokeColor(PlatformColor.black.cgColor)
            context.setLineDash(phase: counter, lengths: [4, 4])
            context.stroke(ants)
        }
        context.restoreGState()
        guard tool.showsHandles else { return }
        context.setFillColor(CGColor(srgbRed: 0x1B / 255, green: 0x74 / 255, blue: 0xCB / 255, alpha: 1))
        context.setStrokeColor(PlatformColor.white.cgColor)
        context.setLineWidth(1)
        for spot in tool.handles(on: marquee) {
            let dot = CGRect(x: spot.x - 4.5, y: spot.y - 4.5, width: 9, height: 9)
            context.fillEllipse(in: dot)
            context.strokeEllipse(in: dot)
        }
    }

    private static func _snap(_ rect: CGRect, in context: CGContext) -> CGRect {
        let device = context.convertToDeviceSpace(rect)
        let minX = device.minX.rounded() + 0.5
        let minY = device.minY.rounded() + 0.5
        return context.convertToUserSpace(CGRect(
            x: minX,
            y: minY,
            width: device.maxX.rounded() + 0.5 - minX,
            height: device.maxY.rounded() + 0.5 - minY
        ))
    }
}

#if os(macOS)
private extension NSCursor {
    @MainActor static let diagonal45 = rotated(45)
    @MainActor static let diagonal135 = rotated(-45)

    static func rotated(_ degrees: CGFloat) -> Cursor {
        let image = NSCursor.resizeLeftRight.image
        let turn = degrees * .pi / 180
        let size = NSSize(
            width: abs(image.size.width * cos(turn)) + abs(image.size.height * sin(turn)),
            height: abs(image.size.width * sin(turn)) + abs(image.size.height * cos(turn))
        )
        let turned = NSImage(size: size, flipped: false) { _ in
            let transform = NSAffineTransform()
            transform.translateX(by: size.width / 2, yBy: size.height / 2)
            transform.rotate(byDegrees: degrees)
            transform.concat()
            image.draw(in: NSRect(x: -image.size.width / 2, y: -image.size.height / 2, width: image.size.width, height: image.size.height))
            return true
        }
        return NSCursor(image: turned, hotSpot: NSPoint(x: size.width / 2, y: size.height / 2))
    }
}
#endif
