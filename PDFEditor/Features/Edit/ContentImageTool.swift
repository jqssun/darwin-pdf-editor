import AppKit
import UniformTypeIdentifiers

@MainActor
final class ContentImageTool: PageTool, ImageCropDelegate {
    private enum Gesture {
        case frame(FrameDrag)
        case add(start: CGPoint, end: CGPoint)
    }

    struct Selection {
        let index: Int
        let page: Page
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

    init(session: EditSession) {
        self.session = session
    }

    var cursor: NSCursor {
        .arrow
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        if let crop { return crop.begin(hit) }
        gesturePage = hit.index
        if let selected, selected.page == hit.page, let drag = FrameDrag(frame, at: hit.point, zoom: hit.zoom) {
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
            _commit(selected.page, index: selected.index, name: drag.name) { try ContentEditing.transform(selected.image, to: ctm, in: $0) }
        case let .add(start, end):
            let rect = CGRect(corners: start, end)
            guard let picked = Self._choose(String(localized: "Choose an image to insert in a page.")) else { return }
            insert(picked, in: rect.width > 8 && rect.height > 8 ? rect : nil, at: start, index: gesturePage)
        case nil:
            break
        }
    }

    func command(_ selector: Selector, editor: DocumentEditor) -> Bool {
        if let crop { return crop.command(selector, editor: editor) }
        switch selector {
        case #selector(NSResponder.cancelOperation(_:)): deselect()
        case #selector(NSResponder.deleteBackward(_:)), #selector(NSResponder.deleteForward(_:)): delete()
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

    func drawUnder(on page: Page, zoom: CGFloat, in context: CGContext) {
        guard crop != nil, let selected, selected.page == page else { return }
        cover?.draw(over: selected.image.frame.insetBy(dx: -1, dy: -1), in: context)
    }

    func draw(on page: Page, zoom: CGFloat, in context: CGContext) {
        if case let .add(start, end) = gesture, page.index == gesturePage {
            EditSession.outline([CGRect(corners: start, end)], zoom: zoom, in: context)
        }
        guard let selected, selected.page == page else { return }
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

    func select(_ image: ContentImage, on page: Page, index: Int) {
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
        _commit(selected.page, index: selected.index, name: String(localized: "Rotate")) {
            try ContentEditing.transform(selected.image, to: ctm, in: $0)
        }
    }

    func delete(name: String = String(localized: "Delete")) {
        guard let selected else { return }
        _commit(selected.page, index: selected.index, name: name, select: false) { try ContentEditing.delete(selected.image, in: $0) }
    }

    func copy() {
        guard let selected, let content = session.content(of: selected.page) else { return }
        ContentClipboard.write(selected.image, in: content, to: session.pasteboard)
    }

    func duplicate() {
        guard let selected, let content = session.content(of: selected.page),
              let clip = try? PageContent(data: ContentEditing.clip([selected.image], in: content)) else { return }
        let center = CGPoint(x: selected.image.frame.midX, y: selected.image.frame.midY)
        session.paste(
            .images(clip),
            on: selected.index,
            at: EditSession.nudge(center, on: selected.page),
            name: String(localized: "Duplicate")
        )
    }

    func replace() {
        guard let selected, let picked = Self._choose(String(localized: "Choose an image to replace the selected one.")) else { return }
        let target = _oriented(picked.size, on: selected.page).fitted(in: selected.image.frame)
        _commit(selected.page, index: selected.index, name: String(localized: "Replace Image")) {
            try ContentEditing.place(picked.image, frame: target, replacing: selected.image, in: $0)
        }
    }

    func insert(
        _ picked: (image: CGImage, size: CGSize),
        in rect: CGRect?,
        at point: CGPoint,
        index: Int,
        name: String = String(localized: "Add Image")
    ) {
        guard let page = session.editor.doc.page(at: index), let content = session.content(of: page) else { return }
        let oriented = _oriented(picked.size, on: page)
        let target = (rect.map { oriented.fitted(in: $0) }
            ?? CGRect(x: point.x - oriented.width / 2, y: point.y - oriented.height / 2, width: oriented.width, height: oriented.height))
            .clamped(in: content.cropBox)
        _commit(page, index: index, name: name) { try ContentEditing.place(picked.image, frame: target, replacing: nil, in: $0) }
    }

    func startCrop() {
        guard let selected, crop == nil, let content = session.content(of: selected.page) else { return }
        let crop = ImageCrop(selected.image.frame, on: selected.page, index: selected.index, editor: session.editor)
        crop.delegate = self
        self.crop = crop
        cover = PageCover(selected.page) { try ContentEditing.delete(selected.image, in: content) }
        session.editor.redraw(page: selected.index)
        session.changed()
    }

    func cropCommitted(_ crop: ImageCrop, editor: DocumentEditor) {
        _endCrop()
        guard crop.changed, let selected else { return }
        let placed = ContentEditing.moved(selected.image.ctm, to: crop.image)
        _commit(selected.page, index: selected.index, name: String(localized: "Crop")) {
            try ContentEditing.crop(selected.image, placed: placed, to: crop.area, in: $0)
        }
    }

    func cropCancelled(_ crop: ImageCrop, editor: DocumentEditor) {
        _endCrop()
    }

    func cropDeleted(_ crop: ImageCrop, editor: DocumentEditor) {
        _endCrop()
        delete()
    }

    func export() {
        guard let selected, let content = session.content(of: selected.page), let picture = ImageCodec.picture(selected.image, in: content)
        else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        let file = NSApp.keyWindow?.representedURL?.deletingPathExtension().lastPathComponent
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

    private func _oriented(_ size: CGSize, on page: Page) -> CGSize {
        page.rotation % 180 == 0 ? size : CGSize(width: size.height, height: size.width)
    }

    private func _commit(_ page: Page, index: Int, name: String, select: Bool = true, _ edit: (PageContent) throws -> Void) {
        selected = nil
        preview = nil
        guard session.commit(on: page, name: name, edit) else { return session.changed() }
        if select, let image = session.content(of: page)?.images.last {
            self.select(image, on: page, index: index)
        } else {
            session.changed()
        }
    }

    private static func _choose(_ message: String) -> (image: CGImage, size: CGSize)? {
        ImagePicker.image(message: message, prompt: String(localized: "Insert")).flatMap(ContentClipboard.picture)
    }
}
