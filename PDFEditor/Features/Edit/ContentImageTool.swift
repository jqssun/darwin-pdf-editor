import AppKit
import PDFKit
import UniformTypeIdentifiers

@MainActor
final class ContentImageTool: PageTool, ImageCropDelegate {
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
    private(set) var crop: ImageCrop?
    private var preview: CGImage?
    private var cover: PageCover?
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
        if let crop { return crop.begin(hit) }
        gesturePage = hit.index
        if let selected, selected.page === hit.page, let drag = FrameDrag(frame, at: hit.point, zoom: hit.zoom) {
            gesture = .frame(drag)
            return
        }
        if let image = _image(at: hit) {
            select(image, on: hit.page, index: hit.index)
            gesture = .frame(FrameDrag(image.frame, start: hit.point))
            return
        }
        deselect()
        gesture = .add(start: hit.point, end: hit.point)
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {
        if let crop { return crop.drag(hit, editor: editor) }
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
        if let crop { return crop.end(hit, editor: editor) }
        let finished = gesture
        gesture = nil
        editor.redraw(page: gesturePage)
        switch finished {
        case let .frame(drag):
            guard let selected, frame != drag.original else { return }
            let ctm = ContentEditing.moved(selected.image.ctm, to: frame)
            _commit(try? ContentEditing.transform(selected.image, to: ctm, in: _content(selected)), on: selected.index, name: drag.name)
        case let .add(start, end):
            let rect = CGRect(corners: start, end)
            guard let picked = chooser(String(localized: "Choose an image to insert in a page.")) else { return }
            insert(picked, in: rect.width > 8 && rect.height > 8 ? rect : nil, at: start, index: gesturePage)
        case nil:
            break
        }
    }

    func key(_ event: NSEvent, editor: DocumentEditor) -> Bool {
        if let crop { return crop.key(event, editor: editor) }
        switch event.keyCode {
        case 53: deselect()
        case 51, 117: delete()
        default: return false
        }
        return true
    }

    func menu(for hit: PageHit, editor: DocumentEditor) -> NSMenu? {
        guard crop == nil else { return nil }
        let menu = NSMenu()
        if let image = _image(at: hit) {
            select(image, on: hit.page, index: hit.index)
            menu.items = [
                ActionItem(String(localized: "Replace")) { [weak self] in self?.replace() },
                .separator(),
                ActionItem(String(localized: "Cut")) { [weak self] in self?.perform(.cut, editor: editor) },
                ActionItem(String(localized: "Copy")) { [weak self] in self?.perform(.copy, editor: editor) },
                ActionItem(String(localized: "Delete")) { [weak self] in self?.delete() },
                .separator(),
                ActionItem(String(localized: "Export…")) { [weak self] in self?.export() }
            ]
        } else {
            menu.items = session.pasteItems(on: hit.index, at: hit.point)
        }
        return menu.items.isEmpty ? nil : menu
    }

    func can(_ command: PageCommand, editor: DocumentEditor) -> Bool {
        guard crop == nil else { return false }
        switch command {
        case .paste, .pasteAndMatchStyle: return session.canPaste(matchingStyle: command == .pasteAndMatchStyle)
        case .cut, .copy, .duplicate, .delete: return selected != nil
        }
    }

    func perform(_ command: PageCommand, editor: DocumentEditor) {
        switch command {
        case .paste, .pasteAndMatchStyle: session.paste(matchingStyle: command == .pasteAndMatchStyle)
        case .copy: copy()
        case .cut:
            copy()
            delete(name: String(localized: "Cut"))
        case .duplicate: duplicate()
        case .delete: delete()
        }
    }

    func deactivate(editor: DocumentEditor) {
        crop?.commit(editor: editor)
        deselect()
    }

    func drawUnder(on page: PDFPage, zoom: CGFloat, in context: CGContext) {
        guard crop != nil, let selected, selected.page === page else { return }
        cover?.draw(over: selected.image.frame.insetBy(dx: -1, dy: -1), in: context)
    }

    func draw(on page: PDFPage, zoom: CGFloat, in context: CGContext) {
        if case let .add(start, end) = gesture, session.editor.document.index(for: page) == gesturePage {
            EditSession.outline([CGRect(corners: start, end)], zoom: zoom, in: context)
        }
        guard let selected, selected.page === page else { return }
        if let crop {
            crop.draw(zoom: zoom, in: context) { _paint(selected, in: $0, context: context) }
            return
        }
        if gesture != nil, frame != selected.image.frame {
            context.saveGState()
            context.setAlpha(0.7)
            _paint(selected, in: frame, context: context)
            context.restoreGState()
        }
        FrameHandle.draw(around: frame, zoom: zoom, in: context)
    }

    func select(_ image: ContentImage, on page: PDFPage, index: Int) {
        if let selected { session.editor.redraw(page: selected.index) }
        selected = Selection(index: index, page: page, image: image)
        frame = image.frame
        preview = session.content(of: page).flatMap { ImageCodec.picture(image, in: $0) }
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
            name: String(localized: "Rotate")
        )
    }

    func delete(name: String = String(localized: "Delete")) {
        guard let selected else { return }
        _commit(try? ContentEditing.delete(selected.image, in: _content(selected)), on: selected.index, name: name, select: false)
    }

    func copy() {
        guard let selected else { return }
        ContentClipboard.write(selected.image, in: _content(selected), to: session.pasteboard)
    }

    func duplicate() {
        guard let selected, let clip = try? PageContent(data: ContentEditing.clip([selected.image], in: _content(selected))) else { return }
        let center = CGPoint(x: selected.image.frame.midX, y: selected.image.frame.midY)
        session.paste(
            .images(clip),
            on: selected.index,
            at: EditSession.nudge(center, on: selected.page),
            name: String(localized: "Duplicate")
        )
    }

    func replace() {
        guard let selected, let picked = chooser(String(localized: "Choose an image to replace the selected one.")) else { return }
        let target = ContentEditing.fitted(_oriented(picked.size, on: selected.page), in: selected.image.frame)
        _commit(
            try? ContentEditing.place(picked.image, frame: target, replacing: selected.image, in: _content(selected)),
            on: selected.index,
            name: String(localized: "Replace Image")
        )
    }

    func insert(
        _ picked: (image: CGImage, size: CGSize),
        in rect: CGRect?,
        at point: CGPoint,
        index: Int,
        name: String = String(localized: "Add Image")
    ) {
        guard let page = session.editor.document.page(at: index), let content = session.content(of: page) else { return }
        let oriented = _oriented(picked.size, on: page)
        let target = ContentEditing.clamped(
            rect.map { ContentEditing.fitted(oriented, in: $0) }
                ?? CGRect(
                    x: point.x - oriented.width / 2,
                    y: point.y - oriented.height / 2,
                    width: oriented.width,
                    height: oriented.height
                ),
            in: content.cropBox
        )
        _commit(try? ContentEditing.place(picked.image, frame: target, replacing: nil, in: content), on: index, name: name)
    }

    func startCrop() {
        guard let selected, crop == nil else { return }
        let crop = ImageCrop(selected.image.frame, on: selected.page, index: selected.index, editor: session.editor)
        crop.delegate = self
        self.crop = crop
        cover = PageCover(try? ContentEditing.delete(selected.image, in: _content(selected)))
        session.editor.redraw(page: selected.index)
        session.changed()
    }

    func cropCommitted(_ crop: ImageCrop, editor: DocumentEditor) {
        _endCrop()
        guard crop.changed, let selected else { return }
        _commit(
            try? ContentEditing.crop(
                selected.image,
                placed: ContentEditing.moved(selected.image.ctm, to: crop.image),
                to: crop.area,
                in: _content(selected)
            ),
            on: selected.index,
            name: String(localized: "Crop")
        )
    }

    func cropCancelled(_ crop: ImageCrop, editor: DocumentEditor) {
        _endCrop()
    }

    func cropDeleted(_ crop: ImageCrop, editor: DocumentEditor) {
        _endCrop()
        delete()
    }

    func export() {
        guard let selected, let picture = ImageCodec.picture(selected.image, in: _content(selected)) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        let file = (NSApp.keyWindow?.representedURL ?? session.editor.document.documentURL)?.deletingPathExtension().lastPathComponent
        panel.nameFieldStringValue = String(localized: "Image from \(file ?? String(localized: "Untitled")), page \(selected.index + 1)")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? picture.data(as: .png)?.write(to: url)
    }

    private func _endCrop() {
        crop = nil
        cover = nil
        if let selected { session.editor.redraw(page: selected.index) }
        session.changed()
    }

    private func _paint(_ selected: Selection, in frame: CGRect, context: CGContext) {
        guard let preview else { return }
        context.concatenate(ContentEditing.moved(selected.image.ctm, to: frame))
        context.draw(preview, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    private func _image(at hit: PageHit) -> ContentImage? {
        session.content(of: hit.page)?.images.last { $0.frame.contains(hit.point) }
    }

    private func _content(_ selection: Selection) -> PageContent {
        session.content(of: selection.page)!
    }

    private func _oriented(_ size: CGSize, on page: PDFPage) -> CGSize {
        page.rotation % 180 == 0 ? size : CGSize(width: size.height, height: size.width)
    }

    private func _commit(_ data: Data?, on index: Int, name: String, select: Bool = true) {
        selected = nil
        preview = nil
        guard let page = session.commit(data, on: index, name: name) else { return session.changed() }
        if select, let image = session.content(of: page)?.images.last {
            self.select(image, on: page, index: index)
        } else {
            session.changed()
        }
    }

    private static func choose(_ message: String) -> (image: CGImage, size: CGSize)? {
        ImagePicker.image(message: message, prompt: String(localized: "Insert")).flatMap(ContentClipboard.picture)
    }
}
