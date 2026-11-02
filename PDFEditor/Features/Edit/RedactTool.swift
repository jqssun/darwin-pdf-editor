import AppKit
import PDFKit

@MainActor
final class RedactTool: PageTool {
    private enum Gesture {
        case area(start: CGPoint, end: CGPoint)
        case text
    }

    unowned let session: EditSession
    private let text = TextSelectTool()
    private var gesture: Gesture?
    private var gesturePage = 0

    init(session: EditSession) {
        self.session = session
    }

    var cursor: NSCursor {
        .crosshair
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        gesturePage = hit.index
        if session.isText(at: hit) {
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
            editor.redraw(page: gesturePage)
        case .text:
            text.drag(hit, editor: editor)
        default:
            break
        }
    }

    func end(_ hit: PageHit, editor: DocumentEditor) {
        let finished = gesture
        gesture = nil
        editor.redraw(page: gesturePage)
        switch finished {
        case let .area(start, end):
            let rect = CGRect(corners: start, end)
            if rect.width >= 2, rect.height >= 2 { session.redact([gesturePage: [rect]], text: false) }
        case .text:
            text.end(hit, editor: editor)
            let selection = text.selection
            text.deactivate(editor: editor)
            guard let selection else { return }
            session.redact(selection.lineRects, text: true)
        case nil:
            break
        }
    }

    func deactivate(editor: DocumentEditor) {
        gesture = nil
        text.deactivate(editor: editor)
    }

    func draw(on page: Page, zoom: CGFloat, in context: CGContext) {
        context.setFillColor(session.redactStyle == .blackout ? NSColor.black.cgColor : NSColor.white.withAlphaComponent(0.7).cgColor)
        guard let index = page.index else { return }
        if case let .area(start, end) = gesture, index == gesturePage {
            context.fill(CGRect(corners: start, end))
        }
        if let selection = text.selection {
            context.fill(selection.lineRects(at: index))
        }
    }
}
