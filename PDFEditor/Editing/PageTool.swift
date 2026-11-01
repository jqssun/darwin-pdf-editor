import AppKit
import PDFKit

struct PageHit {
    let page: PDFPage
    let index: Int
    let point: CGPoint
    let zoom: CGFloat
    let event: NSEvent
}

@MainActor
protocol PageTool: AnyObject {
    var cursor: NSCursor { get }
    func begin(_ hit: PageHit, editor: DocumentEditor)
    func drag(_ hit: PageHit, editor: DocumentEditor)
    func end(_ hit: PageHit, editor: DocumentEditor)
    func draw(on page: PDFPage, zoom: CGFloat, in context: CGContext)
    func key(_ event: NSEvent, editor: DocumentEditor) -> Bool
    func deactivate(editor: DocumentEditor)
}

extension PageTool {
    func draw(on page: PDFPage, zoom: CGFloat, in context: CGContext) {}

    func key(_ event: NSEvent, editor: DocumentEditor) -> Bool {
        false
    }

    func deactivate(editor: DocumentEditor) {}
}

@MainActor
protocol FormFilling: AnyObject {
    func handle(_ hit: PageHit, editor: DocumentEditor) -> Bool
}

@MainActor
protocol PageHosting: AnyObject {
    func host(_ view: NSView, over rect: CGRect, page: Int)
    func unhost(_ view: NSView)
}
