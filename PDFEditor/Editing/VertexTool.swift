import SwiftUI

@MainActor
class VertexTool: PageTool, ObservableObject {
    struct Hints {
        let start: LocalizedStringKey
        let next: LocalizedStringKey
        let end: LocalizedStringKey
    }

    enum Closing {
        case none, implicit, explicit
    }

    let minimum: Int
    let closing: Closing
    let hints: Hints
    @Published private(set) var placed = 0
    private(set) var vertices: [CGPoint] = [] {
        didSet {
            if placed != vertices.count { placed = vertices.count }
        }
    }

    private(set) var page: Page?
    private(set) var index = 0
    private(set) var dragging = false
    private var before: [CGPoint] = []
    private var ignoring = false

    init(minimum: Int, closing: Closing = .implicit, hints: Hints) {
        self.minimum = minimum
        self.closing = closing
        self.hints = hints
    }

    var cursor: Cursor {
        .crosshair
    }

    var tint: PlatformColor {
        .accent
    }

    var canComplete: Bool {
        vertices.count >= minimum
    }

    var hint: LocalizedStringKey {
        placed == 0 ? hints.start : placed < minimum ? hints.next : hints.end
    }

    func snap(_ hit: PageHit, from anchor: CGPoint?) -> CGPoint {
        Self.aligned(hit.point, to: anchor, hit: hit)
    }

    static func aligned(_ point: CGPoint, to anchor: CGPoint?, hit: PageHit) -> CGPoint {
        guard let anchor, !hit.event.modifierFlags.contains(.option) else { return point }
        return point.aligned(to: anchor, within: 20 / hit.zoom)
    }

    func finish(_ vertices: [CGPoint], on page: Page, at index: Int, editor: DocumentEditor) {}

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        ignoring = false
        dragging = false
        if page != nil, hit.index != index || hit.event.clickCount > 1 {
            if canComplete {
                complete(editor: editor)
                ignoring = true
                return
            }
            if hit.index != index {
                cancel(editor: editor)
            }
        }
        before = vertices
        guard vertices.isEmpty else { return }
        page = hit.page
        index = hit.index
        vertices = [_snap(hit)]
        editor.preview(page: index)
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {
        guard !ignoring, page != nil, hit.index == index else { return }
        let point = _snap(hit)
        if dragging {
            vertices[vertices.count - 1] = point
        } else {
            vertices.append(point)
            dragging = true
        }
        editor.preview(page: index)
    }

    func end(_ hit: PageHit, editor: DocumentEditor) {
        guard !ignoring, page != nil, hit.index == index, let start = vertices.first else { return }
        let point = _snap(hit)
        if dragging {
            vertices[vertices.count - 1] = point
            dragging = false
        } else if point != vertices.last {
            vertices.append(point)
        }
        let dropped = vertices.count == 2 && vertices[1].distance(to: start) * hit.zoom < 10
        if dropped {
            vertices.removeLast()
        }
        _record(from: before, editor: editor)
        if !dropped, closing != .none, hit.point.distance(to: start) * hit.zoom <= 22, vertices.count > minimum {
            vertices.removeLast()
            if closing == .explicit {
                vertices.append(start)
            }
            complete(editor: editor)
        }
        editor.preview(page: index)
    }

    func command(_ key: KeyCommand, editor: DocumentEditor) -> Bool {
        guard !vertices.isEmpty else { return false }
        switch key {
        case .newline: complete(editor: editor)
        case .cancel: cancel(editor: editor)
        default: return false
        }
        return true
    }

    func complete(editor: DocumentEditor) {
        guard let page, canComplete else { return }
        let (vertices, index) = (vertices, index)
        cancel(editor: editor)
        finish(vertices, on: page, at: index, editor: editor)
    }

    func cancel(editor: DocumentEditor) {
        editor.undoManager.removeAllActions(withTarget: self)
        vertices = []
        page = nil
        dragging = false
        editor.preview(page: index)
    }

    func deactivate(editor: DocumentEditor) {
        guard page != nil else { return }
        #if os(iOS)
        if canComplete { return complete(editor: editor) }
        #endif
        cancel(editor: editor)
    }

    func draws(_ layer: ToolLayer, on page: Page) -> Bool {
        layer == .decor && page == self.page && !vertices.isEmpty
    }

    func draw(on page: Page, zoom: CGFloat, in context: CGContext) {
        guard page == self.page, vertices.count == 1, let start = vertices.first else { return }
        let arm = 15 / zoom
        context.saveGState()
        context.setStrokeColor(tint.cgColor)
        context.setLineWidth(2 / zoom)
        context.setLineDash(phase: 0, lengths: [])
        context.move(to: CGPoint(x: start.x - arm, y: start.y))
        context.addLine(to: CGPoint(x: start.x + arm, y: start.y))
        context.move(to: CGPoint(x: start.x, y: start.y - arm))
        context.addLine(to: CGPoint(x: start.x, y: start.y + arm))
        context.strokePath()
        context.restoreGState()
    }

    private func _snap(_ hit: PageHit) -> CGPoint {
        snap(hit, from: dragging ? vertices[vertices.count - 2] : vertices.last).clamped(in: hit.page.cropBox)
    }

    private func _record(from old: [CGPoint], editor: DocumentEditor) {
        guard old != vertices else { return }
        let undo = editor.undoManager
        let grouped = !undo.isUndoing && !undo.isRedoing
        if grouped { undo.beginUndoGrouping() }
        undo.registerUndo(withTarget: self) { tool in
            let now = tool.vertices
            tool.vertices = old
            tool._record(from: now, editor: editor)
            editor.preview(page: tool.index)
        }
        if grouped { undo.endUndoGrouping() }
    }
}

struct VertexBanner: View {
    let editor: DocumentEditor
    @ObservedObject var tool: VertexTool

    var body: some View {
        Text(tool.hint).foregroundStyle(.secondary)
        HStack {
            Button("Undo") { editor.undoManager.undo() }
                .disabled(tool.placed == 0)
                .rowButton()
            Button("Complete") { tool.complete(editor: editor) }
                .disabled(!tool.canComplete)
                .rowButton()
        }
    }
}

extension CGPoint {
    func aligned(to anchor: CGPoint, within limit: CGFloat) -> CGPoint {
        let (dx, dy) = (x - anchor.x, y - anchor.y)
        if abs(dy) < limit { return CGPoint(x: x, y: anchor.y) }
        if abs(dx) < limit { return CGPoint(x: anchor.x, y: y) }
        if abs(abs(dx) - abs(dy)) < limit {
            let side = (abs(dx) + abs(dy)) / 2
            return CGPoint(x: anchor.x + (dx < 0 ? -side : side), y: anchor.y + (dy < 0 ? -side : side))
        }
        return self
    }
}
