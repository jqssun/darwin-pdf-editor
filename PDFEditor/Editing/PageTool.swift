import AppKit
import PDFKit

struct PageHit {
    let page: PDFPage
    let index: Int
    let point: CGPoint
    let zoom: CGFloat
    let event: NSEvent

    func annotation(where match: (PDFAnnotation) -> Bool) -> PDFAnnotation? {
        let slack = 4 / zoom
        return page.annotations.reversed().first {
            $0.shouldDisplay && match($0) && $0.bounds.insetBy(dx: -slack, dy: -slack).contains(point)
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
}

enum PageCommand {
    case cut, copy, paste, pasteAndMatchStyle, duplicate, delete
}

@MainActor
protocol PageTool: AnyObject {
    var cursor: NSCursor { get }
    func begin(_ hit: PageHit, editor: DocumentEditor)
    func drag(_ hit: PageHit, editor: DocumentEditor)
    func end(_ hit: PageHit, editor: DocumentEditor)
    func draw(on page: PDFPage, zoom: CGFloat, in context: CGContext)
    func drawUnder(on page: PDFPage, zoom: CGFloat, in context: CGContext)
    func command(_ selector: Selector, editor: DocumentEditor) -> Bool
    func menu(for hit: PageHit, editor: DocumentEditor) -> NSMenu?
    func can(_ command: PageCommand, editor: DocumentEditor) -> Bool
    func perform(_ command: PageCommand, editor: DocumentEditor)
    func hides(_ annotation: PDFAnnotation) -> Bool
    func previews(on page: PDFPage) -> [PDFAnnotation]
    func accessory(for page: PDFPage, current: NSView?) -> NSView?
    func pressure(_ event: NSEvent)
    func deactivate(editor: DocumentEditor)
}

extension PageTool {
    func draw(on page: PDFPage, zoom: CGFloat, in context: CGContext) {}

    func drawUnder(on page: PDFPage, zoom: CGFloat, in context: CGContext) {}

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

    func hides(_ annotation: PDFAnnotation) -> Bool {
        false
    }

    func previews(on page: PDFPage) -> [PDFAnnotation] {
        []
    }

    func accessory(for page: PDFPage, current: NSView?) -> NSView? {
        nil
    }

    func pressure(_ event: NSEvent) {}

    func deactivate(editor: DocumentEditor) {}
}

@MainActor
protocol PageHosting: AnyObject {
    var visibleCenter: (index: Int, point: CGPoint)? { get }
    func host(_ view: NSView, over rect: CGRect, page: Int)
    func unhost(_ view: NSView)
}

extension PageHosting {
    var visibleCenter: (index: Int, point: CGPoint)? {
        nil
    }
}
