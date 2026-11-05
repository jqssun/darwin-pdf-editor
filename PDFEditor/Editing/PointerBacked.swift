import CoreGraphics

@MainActor
protocol PointerBacked: PageTool {
    var pointer: PointerTool { get }
}

extension PointerBacked {
    var cursor: Cursor {
        pointer.cursor
    }

    var creates: Bool {
        pointer.creates
    }

    func hover(_ hit: PageHit?, editor: DocumentEditor) -> Cursor? {
        pointer.hover(hit, editor: editor)
    }

    func grabs(_ hit: PageHit, editor: DocumentEditor) -> Bool {
        pointer.grabs(hit, editor: editor)
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        pointer.begin(hit, editor: editor)
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {
        pointer.drag(hit, editor: editor)
    }

    func end(_ hit: PageHit, editor: DocumentEditor) {
        pointer.end(hit, editor: editor)
    }

    func deactivate(editor: DocumentEditor) {
        pointer.deactivate(editor: editor)
    }

    func command(_ key: KeyCommand, editor: DocumentEditor) -> Bool {
        pointer.command(key, editor: editor)
    }

    func drawMarks(on page: Page, zoom: CGFloat, active: Bool, in context: CGContext) {
        pointer.drawMarks(on: page, zoom: zoom, active: active, in: context)
    }

    func hides(_ annotation: Annot) -> Bool {
        pointer.hides(annotation)
    }

    func draw(on page: Page, zoom: CGFloat, in context: CGContext) {
        pointer.draw(on: page, zoom: zoom, in: context)
    }
}
