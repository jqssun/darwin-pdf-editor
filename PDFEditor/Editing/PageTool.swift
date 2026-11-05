import CoreGraphics
import Foundation

struct PageHit {
    let page: Page
    let index: Int
    let point: CGPoint
    let zoom: CGFloat
    let event: PointerEvent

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

#if os(iOS)
enum TapRoute {
    case common
    case commonFirst
    case tool
}
#endif

@MainActor
protocol PageTool: AnyObject {
    var cursor: Cursor { get }
    var undo: UndoManager? { get }
    var creates: Bool { get }
    var drawsTextSelection: Bool { get }
    func hover(_ hit: PageHit?, editor: DocumentEditor) -> Cursor?
    func grabs(_ hit: PageHit, editor: DocumentEditor) -> Bool
    func begin(_ hit: PageHit, editor: DocumentEditor)
    func drag(_ hit: PageHit, editor: DocumentEditor)
    func end(_ hit: PageHit, editor: DocumentEditor)
    func draw(on page: Page, zoom: CGFloat, in context: CGContext)
    func drawUnder(on page: Page, zoom: CGFloat, in context: CGContext)
    func drawMarks(on page: Page, zoom: CGFloat, active: Bool, in context: CGContext)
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
    func route(_ hit: PageHit, editor: DocumentEditor) -> TapRoute
    func tap(_ hit: PageHit, editor: DocumentEditor)
    #endif
}

extension PageTool {
    var undo: UndoManager? {
        nil
    }

    var creates: Bool {
        true
    }

    var drawsTextSelection: Bool {
        false
    }

    #if os(iOS)
    func route(_ hit: PageHit, editor: DocumentEditor) -> TapRoute {
        .tool
    }

    func tap(_ hit: PageHit, editor: DocumentEditor) {
        begin(hit, editor: editor)
        end(hit, editor: editor)
    }
    #endif

    func hover(_ hit: PageHit?, editor: DocumentEditor) -> Cursor? {
        nil
    }

    func grabs(_ hit: PageHit, editor: DocumentEditor) -> Bool {
        true
    }

    func draw(on page: Page, zoom: CGFloat, in context: CGContext) {}

    func drawUnder(on page: Page, zoom: CGFloat, in context: CGContext) {}

    func drawMarks(on page: Page, zoom: CGFloat, active: Bool, in context: CGContext) {}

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
}

@MainActor
protocol PageHosting: AnyObject {
    var zoom: CGFloat { get }
    var currentPage: Int? { get }
    var visibleCenter: (index: Int, point: CGPoint)? { get }
    var topLeft: (index: Int, point: CGPoint)? { get }
    var fitWidthZoom: CGFloat? { get }
    func point(of event: PointerEvent, on page: Int) -> CGPoint?
    func windowPoint(_ point: CGPoint, on page: Int) -> CGPoint?
    func visibleRect(on page: Int) -> CGRect?
    func host(_ view: PlatformView, over rect: CGRect, page: Int)
    func unhost(_ view: PlatformView)
    func textSelectionChanged(on pages: Set<Int>)
}

extension PageHosting {
    func textSelectionChanged(on pages: Set<Int>) {}

    var visibleCenter: (index: Int, point: CGPoint)? {
        nil
    }

    var topLeft: (index: Int, point: CGPoint)? {
        nil
    }
}
