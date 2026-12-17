import CoreGraphics

@MainActor
final class FieldTool: PageTool {
    let kind: FieldKind
    var group: Field?
    private var box: BoxDrag?

    init(_ kind: FieldKind) {
        self.kind = kind
    }

    var cursor: Cursor {
        .crosshair
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        box = BoxDrag(hit)
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {
        box?.track(hit)
        editor.preview(page: hit.index)
    }

    func end(_ hit: PageHit, editor: DocumentEditor) {
        guard var box else { return }
        box.track(hit)
        self.box = nil
        editor.preview(page: hit.index)
        let turned = box.page.rotation % 180 != 0
        let size = turned ? CGSize(width: kind.size.height, height: kind.size.width) : kind.size
        _place(box.isFlat(zoom: hit.zoom) ? box.centered(size) : box.bounds, on: box.page, editor: editor)
    }

    func command(_ key: KeyCommand, editor: DocumentEditor) -> Bool {
        leave(key, editor: editor)
    }

    func draws(_ layer: ToolLayer, on page: Page) -> Bool {
        layer == .decor && page == box?.page && box?.moved == true
    }

    func draw(on page: Page, zoom: CGFloat, in context: CGContext) {
        guard let box, page == box.page, box.moved else { return }
        FrameHandle.outline([box.bounds], zoom: zoom, in: context)
    }

    func deactivate(editor: DocumentEditor) {
        box = nil
    }

    private func _place(_ rect: CGRect, on page: Page, editor: DocumentEditor) {
        guard editor.session(FormsSession.self).permits(then: { [weak self] in self?._place(rect, on: page, editor: editor) })
        else { return }
        var widget: Annot?
        editor.perform(FieldAuthoring.addName) {
            let made = FieldAuthoring.make(kind, rect: rect, on: page, joining: group)
            editor.add([made], to: page, name: FieldAuthoring.addName)
            widget = made
        }
        if let widget { editor.select([widget]) }
    }
}
