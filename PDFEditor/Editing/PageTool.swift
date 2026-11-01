import AppKit
import PDFKit

struct PageHit {
    let page: PDFPage
    let index: Int
    let point: CGPoint
    let zoom: CGFloat
    let event: NSEvent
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
    func key(_ event: NSEvent, editor: DocumentEditor) -> Bool
    func menu(for hit: PageHit, editor: DocumentEditor) -> NSMenu?
    func can(_ command: PageCommand, editor: DocumentEditor) -> Bool
    func perform(_ command: PageCommand, editor: DocumentEditor)
    func hides(_ annotation: PDFAnnotation) -> Bool
    func pressure(_ event: NSEvent)
    func deactivate(editor: DocumentEditor)
}

extension PageTool {
    func draw(on page: PDFPage, zoom: CGFloat, in context: CGContext) {}

    func drawUnder(on page: PDFPage, zoom: CGFloat, in context: CGContext) {}

    func key(_ event: NSEvent, editor: DocumentEditor) -> Bool {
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

    func pressure(_ event: NSEvent) {}

    func deactivate(editor: DocumentEditor) {}
}

@MainActor
protocol FormFilling: AnyObject {
    func handle(_ hit: PageHit, editor: DocumentEditor) -> Bool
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
