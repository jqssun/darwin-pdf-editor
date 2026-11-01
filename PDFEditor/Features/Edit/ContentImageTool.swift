import AppKit
import PDFKit

@MainActor
final class ContentImageTool: PageTool {
    private enum Gesture {
        case frame(FrameDrag)
        case add(start: CGPoint, end: CGPoint)
    }

    struct Selection {
        let index: Int
        let page: PDFPage
        let image: ContentImage
    }

    unowned let session: EditSession
    private(set) var selected: Selection?
    private(set) var frame = CGRect.null
    private var preview: CGImage?
    private var gesture: Gesture?
    private var gesturePage = 0
    var chooser: @MainActor (String) -> (image: CGImage, size: CGSize)? = ContentImageTool.choose

    init(session: EditSession) {
        self.session = session
    }

    var cursor: NSCursor {
        .arrow
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        gesturePage = hit.index
        if let selected, selected.page === hit.page, let drag = FrameDrag(frame, at: hit.point, zoom: hit.zoom) {
            gesture = .frame(drag)
            return
        }
        if let image = session.content(of: hit.page)?.images.last(where: { $0.frame.contains(hit.point) }) {
            select(image, on: hit.page, index: hit.index)
            gesture = .frame(FrameDrag(image.frame, start: hit.point))
            return
        }
        deselect()
        gesture = .add(start: hit.point, end: hit.point)
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {
        switch gesture {
        case let .frame(drag):
            frame = drag.frame(at: hit.point, keepingAspect: true)
        case let .add(start, _) where hit.index == gesturePage:
            gesture = .add(start: start, end: hit.point)
        default:
            return
        }
        editor.redraw(page: gesturePage)
    }

    func end(_ hit: PageHit, editor: DocumentEditor) {
        let finished = gesture
        gesture = nil
        editor.redraw(page: gesturePage)
        switch finished {
        case let .frame(drag):
            guard let selected, frame != drag.original else { return }
            let ctm = ContentEditing.moved(selected.image.ctm, to: frame)
            _commit(
                try? ContentEditing.transform(selected.image, to: ctm, in: _content(selected)),
                on: selected.index,
                name: drag.name,
                expect: frame
            )
        case let .add(start, end):
            let rect = CGRect(corners: start, end)
            guard let page = editor.document.page(at: gesturePage),
                  let picked = chooser(String(localized: "Choose an image to insert in a page.")) else { return }
            insert(
                picked.image,
                size: picked.size,
                in: rect.width > 8 && rect.height > 8 ? rect : nil,
                at: start,
                on: page,
                index: gesturePage
            )
        case nil:
            break
        }
    }

    func key(_ event: NSEvent, editor: DocumentEditor) -> Bool {
        switch event.keyCode {
        case 51, 117: delete()
        case 53: deselect()
        default: return false
        }
        return true
    }

    func deactivate(editor: DocumentEditor) {
        deselect()
    }

    func draw(on page: PDFPage, zoom: CGFloat, in context: CGContext) {
        if case let .add(start, end) = gesture, session.editor.document.index(for: page) == gesturePage {
            EditSession.outline([CGRect(corners: start, end)], zoom: zoom, in: context)
        }
        guard let selected, selected.page === page else { return }
        if gesture != nil, let preview, frame != selected.image.frame {
            context.saveGState()
            context.setAlpha(0.7)
            context.concatenate(ContentEditing.moved(selected.image.ctm, to: frame))
            context.draw(preview, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            context.restoreGState()
        }
        FrameHandle.draw(around: frame, zoom: zoom, in: context)
    }

    func select(_ image: ContentImage, on page: PDFPage, index: Int) {
        if let selected { session.editor.redraw(page: selected.index) }
        selected = Selection(index: index, page: page, image: image)
        frame = image.frame
        preview = session.content(of: page).flatMap { ImageCodec.render(image.ref, reader: $0.reader, mask: image.isMask)?.makeImage() }
        session.editor.redraw(page: index)
        session.changed()
    }

    func deselect() {
        guard let selected else { return }
        self.selected = nil
        preview = nil
        session.editor.redraw(page: selected.index)
        session.changed()
    }

    func rotate(left: Bool) {
        guard let selected else { return }
        let ctm = ContentEditing.rotated(selected.image.ctm, by: left ? .pi / 2 : -.pi / 2)
        _commit(
            try? ContentEditing.transform(selected.image, to: ctm, in: _content(selected)),
            on: selected.index,
            name: String(localized: "Rotate"),
            expect: CGRect(x: 0, y: 0, width: 1, height: 1).applying(ctm)
        )
    }

    func delete() {
        guard let selected else { return }
        _commit(
            try? ContentEditing.delete(selected.image, in: _content(selected)),
            on: selected.index,
            name: String(localized: "Delete"),
            expect: nil
        )
    }

    func replace() {
        guard let selected, let picked = chooser(String(localized: "Choose an image to replace the selected one.")) else { return }
        let target = ContentEditing.fitted(_oriented(picked.size, on: selected.page), in: selected.image.frame)
        _commit(
            try? ContentEditing.place(picked.image, frame: target, replacing: selected.image, in: _content(selected)),
            on: selected.index,
            name: String(localized: "Replace Image"),
            expect: target
        )
    }

    func insert(_ image: CGImage, size: CGSize, in rect: CGRect?, at point: CGPoint, on page: PDFPage, index: Int) {
        guard let content = session.content(of: page) else { return }
        let oriented = _oriented(size, on: page)
        let box = content.cropBox
        var target = rect.map { ContentEditing.fitted(oriented, in: $0) }
            ?? CGRect(x: point.x - oriented.width / 2, y: point.y - oriented.height / 2, width: oriented.width, height: oriented.height)
        if target.width > box.width || target.height > box.height { target = ContentEditing.fitted(oriented, in: box) }
        target.origin.x = min(max(target.minX, box.minX), box.maxX - target.width)
        target.origin.y = min(max(target.minY, box.minY), box.maxY - target.height)
        _commit(
            try? ContentEditing.place(image, frame: target, replacing: nil, in: content),
            on: index,
            name: String(localized: "Add Image"),
            expect: target
        )
    }

    private func _content(_ selection: Selection) -> PageContent {
        session.content(of: selection.page)!
    }

    private func _oriented(_ size: CGSize, on page: PDFPage) -> CGSize {
        page.rotation % 180 == 0 ? size : CGSize(width: size.height, height: size.width)
    }

    private func _commit(_ data: Data?, on index: Int, name: String, expect: CGRect?) {
        selected = nil
        preview = nil
        guard let page = session.commit(data, on: index, name: name) else { return session.changed() }
        let near = { (a: CGFloat, b: CGFloat) in abs(a - b) < 0.5 }
        if let expect, let image = session.content(of: page)?.images.last(where: {
            near($0.frame.minX, expect.minX) && near($0.frame.minY, expect.minY) && near($0.frame.width, expect.width) && near(
                $0.frame.height,
                expect.height
            )
        }) {
            select(image, on: page, index: index)
        } else {
            session.changed()
        }
    }

    private static func choose(_ message: String) -> (image: CGImage, size: CGSize)? {
        guard let image = ImagePicker.image(message: message, prompt: String(localized: "Insert")),
              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return (cgImage, image.size)
    }
}
