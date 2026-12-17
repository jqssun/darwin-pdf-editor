import CoreGraphics
import Foundation

struct PageHit {
    let page: Page
    let index: Int
    let point: CGPoint
    let zoom: CGFloat
    let event: PointerEvent

    func moved(to point: CGPoint) -> PageHit {
        PageHit(page: page, index: index, point: point, zoom: zoom, event: event)
    }

    func annotation(where match: (Annot) -> Bool) -> Annot? {
        let slack = (event.isTouch ? 12 : 4) / zoom
        return page.annots.reversed().first {
            $0.isVisible && match($0) && $0.rect.insetBy(dx: -slack, dy: -slack).contains(point)
        }
    }
}

enum PageCommand {
    case cut, copy, paste, pasteAndMatchStyle, duplicate, delete, selectAll
}

extension KeyCommand {
    var nudge: CGVector? {
        guard case let .move(direction, extend) = self else { return nil }
        let step: CGFloat = extend ? 10 : 1
        return switch direction {
        case .left: CGVector(dx: -step, dy: 0)
        case .right: CGVector(dx: step, dy: 0)
        case .down: CGVector(dx: 0, dy: -step)
        case .up: CGVector(dx: 0, dy: step)
        }
    }
}

enum ToolLayer {
    case under
    case marks
    case decor
}

@MainActor
protocol PageTool: AnyObject {
    var cursor: Cursor { get }
    var undo: UndoManager? { get }
    var drawsTextSelection: Bool { get }
    func hover(_ hit: PageHit?, editor: DocumentEditor) -> Cursor?
    func begin(_ hit: PageHit, editor: DocumentEditor)
    func drag(_ hit: PageHit, editor: DocumentEditor)
    func drag(_ hits: [PageHit], editor: DocumentEditor)
    func end(_ hit: PageHit, editor: DocumentEditor)
    func draw(on page: Page, zoom: CGFloat, in context: CGContext)
    func drawUnder(on page: Page, zoom: CGFloat, in context: CGContext)
    func drawMarks(on page: Page, zoom: CGFloat, active: Bool, in context: CGContext)
    func draws(_ layer: ToolLayer, on page: Page) -> Bool
    func command(_ key: KeyCommand, editor: DocumentEditor) -> Bool
    func menu(for hit: PageHit, editor: DocumentEditor) -> [MenuNode]
    func can(_ command: PageCommand, editor: DocumentEditor) -> Bool
    func perform(_ command: PageCommand, editor: DocumentEditor)
    func hides(_ annotation: Annot) -> Bool
    func previews(on page: Page) -> [Annot]
    func accessory(for page: Page, current: PlatformView?) -> PlatformView?
    func pressure(_ event: PointerEvent)
    func deactivate(editor: DocumentEditor)
    #if os(iOS)
    func grabs(_ hit: PageHit, editor: DocumentEditor) -> Bool
    func route(_ touch: TouchHit, editor: DocumentEditor) -> TapRoute
    #endif
}

extension PageTool {
    var undo: UndoManager? {
        nil
    }

    var drawsTextSelection: Bool {
        false
    }

    func hover(_ hit: PageHit?, editor: DocumentEditor) -> Cursor? {
        nil
    }

    func drag(_ hits: [PageHit], editor: DocumentEditor) {
        if let hit = hits.last { drag(hit, editor: editor) }
    }

    func draw(on page: Page, zoom: CGFloat, in context: CGContext) {}

    func drawUnder(on page: Page, zoom: CGFloat, in context: CGContext) {}

    func drawMarks(on page: Page, zoom: CGFloat, active: Bool, in context: CGContext) {}

    func draws(_ layer: ToolLayer, on page: Page) -> Bool {
        false
    }

    func command(_ key: KeyCommand, editor: DocumentEditor) -> Bool {
        false
    }

    func menu(for hit: PageHit, editor: DocumentEditor) -> [MenuNode] {
        []
    }

    func can(_ command: PageCommand, editor: DocumentEditor) -> Bool {
        false
    }

    func perform(_ command: PageCommand, editor: DocumentEditor) {}

    func hides(_ annotation: Annot) -> Bool {
        false
    }

    func previews(on page: Page) -> [Annot] {
        []
    }

    func accessory(for page: Page, current: PlatformView?) -> PlatformView? {
        nil
    }

    func pressure(_ event: PointerEvent) {}

    func deactivate(editor: DocumentEditor) {}

    func leave(_ key: KeyCommand, editor: DocumentEditor) -> Bool {
        guard key == .cancel else { return false }
        editor.use(editor.pointer)
        return true
    }
}

@MainActor
protocol PageHosting: AnyObject {
    var zoom: CGFloat { get }
    var cursor: Cursor { get }
    var currentPage: Int? { get }
    var visibleCenter: (index: Int, point: CGPoint)? { get }
    var topLeft: (index: Int, point: CGPoint)? { get }
    var fitWidthZoom: CGFloat? { get }
    func point(of event: PointerEvent, on page: Int) -> CGPoint?
    func windowPoint(_ point: CGPoint, on page: Int) -> CGPoint?
    func viewRect(_ rect: CGRect, page: Int) -> CGRect?
    func visibleRect(on page: Int) -> CGRect?
    func host(_ view: PlatformView, over rect: CGRect, page: Int)
    func unhost(_ view: PlatformView, refocus: Bool)
    func textSelectionChanged(on pages: Set<Int>)
    func redraw(page: Int)
    func preview(page: Int, rect: CGRect?)
}

extension PageHosting {
    func unhost(_ view: PlatformView) {
        unhost(view, refocus: true)
    }

    func textSelectionChanged(on pages: Set<Int>) {}

    var visibleCenter: (index: Int, point: CGPoint)? {
        nil
    }

    var topLeft: (index: Int, point: CGPoint)? {
        nil
    }
}
