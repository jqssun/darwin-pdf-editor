import PDFKit

@MainActor
final class RedactTool: PageTool {
    private enum Gesture {
        case area(start: CGPoint, end: CGPoint)
        case text
    }

    unowned let session: ContentsSession
    private let text = TextSelectTool()
    private var gesture: Gesture?
    private var gesturePage = 0

    init(session: ContentsSession) {
        self.session = session
    }

    var cursor: Cursor {
        .crosshair
    }

    var drawsTextSelection: Bool {
        true
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        gesturePage = hit.index
        if editor.isText(at: hit) {
            gesture = .text
            text.begin(hit, editor: editor)
        } else {
            gesture = .area(start: hit.point, end: hit.point)
        }
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {
        switch gesture {
        case let .area(start, _) where hit.index == gesturePage:
            gesture = .area(start: start, end: hit.point)
            editor.preview(page: gesturePage)
        case .text:
            text.drag(hit, editor: editor)
        default:
            break
        }
    }

    func end(_ hit: PageHit, editor: DocumentEditor) {
        let finished = gesture
        gesture = nil
        editor.preview(page: gesturePage)
        switch finished {
        case let .area(start, end):
            let rect = CGRect(corners: start, end)
            let index = gesturePage
            if rect.width >= 2, rect.height >= 2 { Task { await session.redact([index: [rect]], text: false) } }
        case .text:
            text.end(hit, editor: editor)
            let selection = text.selection
            text.deactivate(editor: editor)
            guard let rects = selection?.lineRects else { return }
            Task { await session.redact(rects, text: true) }
        case nil:
            break
        }
    }

    func deactivate(editor: DocumentEditor) {
        gesture = nil
        text.deactivate(editor: editor)
    }

    func draws(_ layer: ToolLayer, on page: Page) -> Bool {
        guard layer == .decor, let index = page.index else { return false }
        let area = if case .area = gesture { index == gesturePage } else { false }
        return area || text.selection?.indices.contains(index) == true
    }

    func draw(on page: Page, zoom: CGFloat, in context: CGContext) {
        let fill = session.redactStyle == .blackout ? PlatformColor.black : PlatformColor.white.withAlphaComponent(0.7)
        context.setFillColor(fill.cgColor)
        guard let index = page.index else { return }
        if case let .area(start, end) = gesture, index == gesturePage {
            context.fill(CGRect(corners: start, end))
        }
        if let selection = text.selection {
            context.fill(selection.lineRects(at: index))
        }
    }
}
