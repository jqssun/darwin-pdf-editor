import CoreGraphics
import Foundation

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

    unowned let session: ContentsSession
    private(set) var selected: Selection?
    private(set) var frame = CGRect.null
    private(set) var crop: ImageCrop?
    private var preview: CGImage?
    private var cover: PageCover?
    private var gesture: Gesture?
    private var gesturePage = 0

    init(session: ContentsSession) {
        self.session = session
    }

    var cursor: Cursor {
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
        editor.preview(page: gesturePage)
    }

    func end(_ hit: PageHit, editor: DocumentEditor) {
        if let crop { return crop.end(hit, editor: editor) }
        let finished = gesture
        gesture = nil
        editor.preview(page: gesturePage)
        switch finished {
        case let .frame(drag):
            guard let selected, frame != drag.original else { return }
            let frame = frame
            _commit(selected.page, index: selected.index, name: drag.name) { try ContentEditing.move(selected.image, to: frame, in: $0) }
        case let .add(start, end):
            let rect = CGRect(corners: start, end)
            let index = gesturePage
            Task {
                let message = String(localized: "Choose an image to insert in a page.")
                guard let picked = await _choose(message, at: rect, page: index) else { return }
                insert(picked, in: rect.width > 8 && rect.height > 8 ? rect : nil, at: start, index: index)
            }
        case nil:
            break
        }
    }

    func command(_ key: KeyCommand, editor: DocumentEditor) -> Bool {
        if let crop { return crop.command(key, editor: editor) }
        switch key {
        case .cancel: deselect()
        case .deleteBackward, .deleteForward: delete()
        default: return false
        }
        return true
    }

    func menu(for hit: PageHit, editor: DocumentEditor) -> [MenuNode] {
        guard crop == nil else { return [] }
        if let image = _image(at: hit) {
            select(image, on: hit.page, index: hit.index)
            return [
                .action(String(localized: "Replace")) { [weak self] in Task { await self?.replace() } },
                .divider,
                .action(String(localized: "Cut")) { [weak self] in self?.perform(.cut, editor: editor) },
                .action(String(localized: "Copy")) { [weak self] in self?.perform(.copy, editor: editor) },
                .action(String(localized: "Delete")) { [weak self] in self?.delete() },
                .divider,
                .action(String(localized: "Export…")) { [weak self] in self?.export() }
            ]
        } else {
            return session.pasteItems(on: hit.index, at: hit.point)
        }
    }

    func can(_ command: PageCommand, editor: DocumentEditor) -> Bool {
        guard crop == nil else { return false }
        switch command {
        case .paste, .pasteAndMatchStyle: return session.canPaste(matchingStyle: command == .pasteAndMatchStyle)
        case .cut, .copy, .duplicate, .delete: return selected != nil
        case .selectAll: return false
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
        case .selectAll: break
        }
    }

    func deactivate(editor: DocumentEditor) {
        crop?.commit(editor: editor)
        deselect()
    }

    func draws(_ layer: ToolLayer, on page: Page) -> Bool {
        switch layer {
        case .under:
            return crop != nil && selected?.page == page
        case .marks:
            return false
        case .decor:
            let adding = if case .add = gesture { page.index == gesturePage } else { false }
            return adding || selected?.page == page
        }
    }

    func drawUnder(on page: Page, zoom: CGFloat, in context: CGContext) {
        guard crop != nil, let selected, selected.page == page else { return }
        cover?.draw(over: selected.image.frame.insetBy(dx: -1, dy: -1), in: context)
    }

    func draw(on page: Page, zoom: CGFloat, in context: CGContext) {
        if case let .add(start, end) = gesture, page.index == gesturePage {
            FrameHandle.outline([CGRect(corners: start, end)], zoom: zoom, in: context)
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
        if let selected { session.editor.preview(page: selected.index) }
        selected = Selection(index: index, page: page, image: image)
        frame = image.frame
        preview = session.content(of: page).flatMap { ImageCodec.picture(image, in: $0) }
        session.editor.preview(page: index)
        session.changed()
    }

    func deselect() {
        guard let selected else { return }
        self.selected = nil
        preview = nil
        session.editor.preview(page: selected.index)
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
        ContentClipboard.write(selected.image, in: content)
    }

    func duplicate() {
        guard let selected, let content = session.content(of: selected.page),
              let clip = try? PageContent(data: ContentEditing.clip([selected.image], in: content)) else { return }
        let center = CGPoint(x: selected.image.frame.midX, y: selected.image.frame.midY)
        session.paste(
            .images(clip),
            on: selected.index,
            at: ContentsSession.nudge(center, on: selected.page),
            name: String(localized: "Duplicate")
        )
    }

    func replace() async {
        let message = String(localized: "Choose an image to replace the selected one.")
        guard let picking = selected, let picked = await _choose(message, at: picking.image.frame, page: picking.index),
              let selected else { return }
        _commit(selected.page, index: selected.index, name: String(localized: "Replace Image")) {
            try Self.replace(selected.image, with: picked, on: selected.page, in: $0)
        }
    }

    func insert(
        _ picked: (image: CGImage, size: CGSize),
        in rect: CGRect?,
        at point: CGPoint,
        index: Int,
        name: String = String(localized: "Add Image")
    ) {
        guard let page = session.editor.doc.page(at: index), session.content(of: page) != nil else { return }
        _commit(page, index: index, name: name) { try Self.insert(picked, in: rect, at: point, on: page, in: $0) }
    }

    static func insert(_ picked: (image: CGImage, size: CGSize), in rect: CGRect?, at point: CGPoint, on page: Page, in content: PageContent) throws {
        let oriented = _oriented(picked.size, on: page)
        let target = (rect.map { oriented.fitted(in: $0) }
            ?? CGRect(x: point.x - oriented.width / 2, y: point.y - oriented.height / 2, width: oriented.width, height: oriented.height))
            .clamped(in: content.cropBox)
        try ContentEditing.place(picked.image, frame: target, replacing: nil, in: content)
    }

    static func replace(_ image: ContentImage, with picked: (image: CGImage, size: CGSize), on page: Page, in content: PageContent) throws {
        try ContentEditing.place(picked.image, frame: _oriented(picked.size, on: page).fitted(in: image.frame), replacing: image, in: content)
    }

    func startCrop() {
        guard let selected, crop == nil, let content = session.content(of: selected.page) else { return }
        let crop = ImageCrop(selected.image.frame, on: selected.page, index: selected.index, editor: session.editor)
        crop.delegate = self
        self.crop = crop
        cover = PageCover(selected.page) { try ContentEditing.delete(selected.image, in: content) }
        session.editor.preview(page: selected.index)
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
        picture.save(page: selected.index, editor: session.editor)
    }

    private func _endCrop() {
        crop = nil
        cover = nil
        if let selected { session.editor.preview(page: selected.index) }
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

    private static func _oriented(_ size: CGSize, on page: Page) -> CGSize {
        page.rotation % 180 == 0 ? size : CGSize(width: size.height, height: size.width)
    }

    private func _commit(_ page: Page, index: Int, name: String, select: Bool = true, _ edit: (PageContent) throws -> Void) {
        let old = session.content(of: page)?.images ?? []
        selected = nil
        preview = nil
        guard session.commit(on: page, name: name, edit) else { return session.changed() }
        let images = session.content(of: page)?.images ?? []
        if select, let image = images.first(where: { new in !old.contains { $0.ref == new.ref && $0.ctm == new.ctm } }) ?? images.last {
            self.select(image, on: page, index: index)
        } else {
            session.changed()
        }
    }

    private func _choose(_ message: String, at rect: CGRect, page: Int) async -> (image: CGImage, size: CGSize)? {
        await ImagePicker.image(message: message, prompt: String(localized: "Insert"), editor: session.editor, at: rect, page: page)
            .flatMap(ContentClipboard.picture)
    }
}
