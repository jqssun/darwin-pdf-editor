import AppKit

struct PageHit {
    let page: Page
    let index: Int
    let point: CGPoint
    let zoom: CGFloat
    let event: NSEvent

    func annotation(where match: (Annot) -> Bool) -> Annot? {
        let slack = 4 / zoom
        return page.annots.reversed().first {
            $0.isVisible && match($0) && $0.rect.insetBy(dx: -slack, dy: -slack).contains(point)
        }
    }
}

final class KeyBindings: NSResponder {
    private let command: (Selector) -> Bool
    private let text: (String) -> Bool
    private var claimed = false

    private init(command: @escaping (Selector) -> Bool, text: @escaping (String) -> Bool) {
        self.command = command
        self.text = text
        super.init()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    static func claim(
        _ event: NSEvent,
        command: @escaping (Selector) -> Bool,
        text: @escaping (String) -> Bool = { _ in false }
    ) -> Bool {
        let bindings = KeyBindings(command: command, text: text)
        bindings.interpretKeyEvents([event])
        return bindings.claimed
    }

    override func doCommand(by selector: Selector) {
        claimed = command(selector) || claimed
    }

    override func insertText(_ string: Any) {
        claimed = (string as? String).map(text) == true || claimed
    }

    static let nudges: [Selector: CGVector] = [
        #selector(NSResponder.moveLeft(_:)): CGVector(dx: -1, dy: 0),
        #selector(NSResponder.moveRight(_:)): CGVector(dx: 1, dy: 0),
        #selector(NSResponder.moveDown(_:)): CGVector(dx: 0, dy: -1),
        #selector(NSResponder.moveUp(_:)): CGVector(dx: 0, dy: 1),
        #selector(NSResponder.moveLeftAndModifySelection(_:)): CGVector(dx: -10, dy: 0),
        #selector(NSResponder.moveRightAndModifySelection(_:)): CGVector(dx: 10, dy: 0),
        #selector(NSResponder.moveDownAndModifySelection(_:)): CGVector(dx: 0, dy: -10),
        #selector(NSResponder.moveUpAndModifySelection(_:)): CGVector(dx: 0, dy: 10)
    ]
}

enum PageCommand {
    case cut, copy, paste, pasteAndMatchStyle, duplicate, delete, selectAll
}

@MainActor
protocol PageTool: AnyObject {
    var cursor: NSCursor { get }
    var undo: UndoManager? { get }
    func hover(_ hit: PageHit?, editor: DocumentEditor) -> NSCursor?
    func begin(_ hit: PageHit, editor: DocumentEditor)
    func drag(_ hit: PageHit, editor: DocumentEditor)
    func end(_ hit: PageHit, editor: DocumentEditor)
    func draw(on page: Page, zoom: CGFloat, in context: CGContext)
    func drawUnder(on page: Page, zoom: CGFloat, in context: CGContext)
    func drawMarks(on page: Page, zoom: CGFloat, active: Bool, in context: CGContext)
    func command(_ selector: Selector, editor: DocumentEditor) -> Bool
    func menu(for hit: PageHit, editor: DocumentEditor) -> NSMenu?
    func can(_ command: PageCommand, editor: DocumentEditor) -> Bool
    func perform(_ command: PageCommand, editor: DocumentEditor)
    func hides(_ annotation: Annot) -> Bool
    func previews(on page: Page) -> [Annot]
    func accessory(for page: Page, current: NSView?) -> NSView?
    func pressure(_ event: NSEvent)
    func deactivate(editor: DocumentEditor)
}

extension PageTool {
    var undo: UndoManager? {
        nil
    }

    func hover(_ hit: PageHit?, editor: DocumentEditor) -> NSCursor? {
        nil
    }

    func draw(on page: Page, zoom: CGFloat, in context: CGContext) {}

    func drawUnder(on page: Page, zoom: CGFloat, in context: CGContext) {}

    func drawMarks(on page: Page, zoom: CGFloat, active: Bool, in context: CGContext) {}

    func command(_ selector: Selector, editor: DocumentEditor) -> Bool {
        false
    }

    func menu(for hit: PageHit, editor: DocumentEditor) -> NSMenu? {
        nil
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

    func accessory(for page: Page, current: NSView?) -> NSView? {
        nil
    }

    func pressure(_ event: NSEvent) {}

    func deactivate(editor: DocumentEditor) {}
}

@MainActor
protocol PageHosting: AnyObject {
    var zoom: CGFloat { get }
    var currentPage: Int? { get }
    var visibleCenter: (index: Int, point: CGPoint)? { get }
    var topLeft: (index: Int, point: CGPoint)? { get }
    var fitWidthZoom: CGFloat? { get }
    func point(of event: NSEvent, on page: Int) -> CGPoint?
    func windowPoint(_ point: CGPoint, on page: Int) -> CGPoint?
    func visibleRect(on page: Int) -> CGRect?
    func host(_ view: NSView, over rect: CGRect, page: Int)
    func unhost(_ view: NSView)
}

extension PageHosting {
    var visibleCenter: (index: Int, point: CGPoint)? {
        nil
    }

    var topLeft: (index: Int, point: CGPoint)? {
        nil
    }
}
