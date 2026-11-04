import AppKit
import PDFKit
import SwiftUI

enum EditTool: String, CaseIterable, Identifiable {
    case text, image, link, redact

    var id: Self {
        self
    }

    var title: String {
        switch self {
        case .text: String(localized: "Text")
        case .image: String(localized: "Image")
        case .link: String(localized: "Link")
        case .redact: String(localized: "Redact")
        }
    }

    var symbol: String {
        switch self {
        case .text: "character.cursor.ibeam"
        case .image: "photo"
        case .link: "link"
        case .redact: "eye.slash"
        }
    }
}

enum EditSettings {
    static let redactStyle = "PDFEditor.edit.redactStyle"
    static let linkType = "PDFEditor.edit.linkType"
    static let style = "PDFEditor.edit.textStyle"
    static let lines = "PDFEditor.edit.textLines"

    static var defaultFontName: String {
        Locale.current.language.languageCode == .japanese && NSFont(name: "HiraMinPro-W3", size: 12) != nil ? "HiraMinPro-W3" : "Helvetica"
    }
}

struct ContentTextStyle: Equatable {
    var font: NSFont
    var color: NSColor
    var alignment: NSTextAlignment

    var bold: Bool {
        font.fontDescriptor.symbolicTraits.contains(.bold)
    }

    var italic: Bool {
        font.fontDescriptor.symbolicTraits.contains(.italic)
    }

    private struct _Saved: Codable {
        let font: String
        let size: Double
        let color: RGBA
        let alignment: TextAlign
    }

    static var stored: ContentTextStyle {
        let saved = UserDefaults.standard.data(forKey: EditSettings.style).flatMap { try? JSONDecoder().decode(_Saved.self, from: $0) }
        let font = saved.flatMap { NSFont(name: $0.font, size: $0.size) } ?? NSFont(name: EditSettings.defaultFontName, size: 12)
            ?? .systemFont(ofSize: 12)
        return ContentTextStyle(font: font, color: saved?.color.ns ?? .black, alignment: saved?.alignment.ns ?? .left)
    }

    func store() {
        let saved = _Saved(font: font.fontName, size: font.pointSize, color: RGBA(color), alignment: TextAlign(alignment))
        UserDefaults.standard.set(try? JSONEncoder().encode(saved), forKey: EditSettings.style)
    }

    var attributes: [NSAttributedString.Key: Any] {
        [.font: font, .foregroundColor: color, .paragraphStyle: NSParagraphStyle.default.aligned(alignment)]
    }
}

enum ContentTextChange {
    case family(String), size(CGFloat), bold(Bool), italic(Bool), color(NSColor), alignment(NSTextAlignment)

    func apply(to font: NSFont, scale: CGFloat = 1) -> NSFont {
        let manager = NSFontManager.shared
        switch self {
        case let .family(name): return manager.convert(font, toFamily: name)
        case let .size(size): return manager.convert(font, toSize: size * scale)
        case let .bold(on): return font.with(.boldFontMask, on)
        case let .italic(on): return font.with(.italicFontMask, on)
        case .color, .alignment: return font
        }
    }

    func apply(to style: ContentTextStyle) -> ContentTextStyle {
        var next = style
        next.font = apply(to: style.font)
        if case let .color(color) = self { next.color = color }
        if case let .alignment(alignment) = self { next.alignment = alignment }
        return next
    }
}

@MainActor
final class EditSession: ObservableObject, EditorSession {
    static let mode = EditorMode.edit
    unowned let editor: DocumentEditor
    @Published var redactStyle: RedactStyle {
        didSet { UserDefaults.standard.set(redactStyle.rawValue, forKey: EditSettings.redactStyle) }
    }

    @Published var typing = ContentTextStyle.stored
    let pasteboard = NSPasteboard.general
    private(set) lazy var text = ContentTextTool(session: self)
    private(set) lazy var image = ContentImageTool(session: self)
    private(set) lazy var link = LinkTool(session: self)
    private(set) lazy var redact = RedactTool(session: self)
    private var cache: [(page: Page, content: PageContent, blocks: [ContentTextBlock]?)] = []
    private var revision = -1

    init(editor: DocumentEditor) {
        self.editor = editor
        redactStyle = RedactStyle(rawValue: UserDefaults.standard.integer(forKey: EditSettings.redactStyle)) ?? .blackout
    }

    func page(_ tool: EditTool) -> PageTool? {
        switch tool {
        case .text: text
        case .image: image
        case .link: link
        case .redact: redact
        }
    }

    func changed() {
        objectWillChange.send()
    }

    func apply(_ change: ContentTextChange) {
        if text.isEditing {
            text.apply(change)
        } else {
            typing = change.apply(to: typing)
            typing.store()
        }
    }

    func content(of page: Page) -> PageContent? {
        if revision != editor.store.revision {
            revision = editor.store.revision
            cache = []
        }
        if let hit = cache.first(where: { $0.page == page }) { return hit.content }
        guard let content = try? PageContent(page: page) else { return nil }
        cache = [(page, content, nil)] + cache.prefix(3)
        return content
    }

    func blocks(of page: Page) -> [ContentTextBlock] {
        guard let content = content(of: page), let index = cache.firstIndex(where: { $0.page == page }) else { return [] }
        if let blocks = cache[index].blocks { return blocks }
        let blocks = ContentTextLayout.blocks(content.glyphs)
        cache[index].blocks = blocks
        return blocks
    }

    @discardableResult
    func commit(on page: Page, name: String, _ edit: (PageContent) throws -> Void) -> Bool {
        do {
            try editor.perform(name) {
                guard let content = content(of: page) else { throw PDFFileReader.Unsupported() }
                try edit(content)
            }
            return true
        } catch {
            NSSound.beep()
            return false
        }
    }

    @discardableResult
    func redact(_ areas: [Int: [CGRect]], text: Bool, style: RedactStyle? = nil) -> Int {
        guard !editor.doc.isSigned || _confirmSigned() else { return 0 }
        let doc = editor.doc
        let pages = Dictionary(areas.compactMap { index, rects in doc.page(at: index).map { ($0, rects) } }) { $0 + $1 }
        var count = 0
        editor.fill(String(localized: "Redact")) {
            count = Redactor.redact(doc, areas: pages, style: style ?? redactStyle, text: text)
        }
        if count == 0 { NSSound.beep() }
        return count
    }

    private func _confirmSigned() -> Bool {
        let alert = NSAlert()
        alert.messageText = String(localized: "Redact signed document?")
        alert.informativeText = String(localized: "Its signatures will become invalid.")
        alert.addButton(withTitle: String(localized: "Redact"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    func canPaste(matchingStyle: Bool) -> Bool {
        matchingStyle ? ContentClipboard.hasText(pasteboard) : ContentClipboard.canRead(pasteboard)
    }

    func paste(matchingStyle: Bool, at spot: (index: Int, point: CGPoint)? = nil) {
        guard let spot = spot ?? editor.host?.visibleCenter,
              let clip = matchingStyle ? ContentClipboard.plain(pasteboard, style: typing) : ContentClipboard.read(pasteboard)
        else { return }
        paste(clip, on: spot.index, at: spot.point, name: String(localized: "Paste"))
    }

    func paste(_ clip: ContentClip, on index: Int, at point: CGPoint, name: String) {
        image.deselect()
        if case .text = clip {} else { select(.image) }
        guard let page = editor.doc.page(at: index), let content = content(of: page) else { return }
        switch clip {
        case let .images(source):
            let frame = source.images.reduce(CGRect.null) { $0.union($1.frame) }
            let target = frame.offsetBy(dx: point.x - frame.midX, dy: point.y - frame.midY).clamped(in: content.cropBox)
            let offset = CGPoint(x: target.midX - frame.midX, y: target.midY - frame.midY)
            guard commit(on: page, name: name, { try ContentEditing.paste(source, by: offset, in: $0) }),
                  let last = self.content(of: page)?.images.last else { return }
            image.select(last, on: page, index: index)
        case let .picture(picture, size):
            image.insert((picture, size), in: nil, at: point, index: index, name: name)
        case let .text(text, width, angle, vertical):
            let angle = angle ?? CGFloat(page.rotation) * .pi / 180
            let box = content.cropBox.applying(CGAffineTransform(rotationAngle: -angle))
            let wrap = ContentEditing.size(of: text, width: nil).width > box.width - 72 ? box.width - 72 : nil
            let place = TextPlacement(centering: text, at: point, width: width ?? wrap, angle: angle, vertical: vertical)
            commit(on: page, name: name) { try ContentEditing.text(text, replacing: nil, in: $0, at: place) }
        }
    }

    func pasteItems(on index: Int, at point: CGPoint) -> [NSMenuItem] {
        let items = [(false, String(localized: "Paste")), (true, String(localized: "Paste and Match Style"))]
        return items.filter { canPaste(matchingStyle: $0.0) }.map { plain, title in
            ActionItem(title) { [weak self] in self?.paste(matchingStyle: plain, at: (index, point)) }
        }
    }

    func isText(at hit: PageHit) -> Bool {
        guard let page = editor.textPage(at: hit.index) else { return false }
        let index = page.characterIndex(at: hit.point)
        guard index >= 0, index != NSNotFound, index < page.numberOfCharacters else { return false }
        return page.characterBounds(at: index).insetBy(dx: -1, dy: -1).contains(hit.point)
    }

    static func nudge(_ point: CGPoint, on page: Page) -> CGPoint {
        let step = CGSize(width: 10, height: -10).applying(page.transform.inverted())
        return CGPoint(x: point.x + step.width, y: point.y + step.height)
    }

    static func outline(_ rects: [CGRect], zoom: CGFloat, alpha: CGFloat = 1, in context: CGContext) {
        context.saveGState()
        context.setStrokeColor(NSColor.controlAccentColor.withAlphaComponent(alpha).cgColor)
        context.setLineWidth(1 / zoom)
        context.setLineDash(phase: 0, lengths: [4 / zoom, 3 / zoom])
        context.addRects(rects)
        context.strokePath()
        context.restoreGState()
    }
}

struct PageCover {
    private let page: CGPDFPage

    init?(_ page: Page, without edit: () throws -> Void) {
        var data: Data?
        guard let diff = try? page.store.record({
            try edit()
            data = page.standalone()
        }) else { return nil }
        page.store.apply(diff)
        guard let data, let cover = CGPDFDocument.open(data)?.page(at: 1) else { return nil }
        self.page = cover
    }

    func draw(over area: CGRect, in context: CGContext) {
        context.saveGState()
        context.clip(to: area)
        context.setFillColor(.white)
        context.fill(area)
        context.drawPDFPage(page)
        context.restoreGState()
    }
}
