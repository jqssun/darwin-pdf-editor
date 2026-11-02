import AppKit
import PDFKit
import SwiftUI

enum EditTool: String, CaseIterable, Identifiable {
    case text, image, link, redact

    var id: Self {
        self
    }

    var title: LocalizedStringKey {
        switch self {
        case .text: "Text"
        case .image: "Image"
        case .link: "Link"
        case .redact: "Redact"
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

struct PageEdit {
    let index: Int
    let data: Data?
    var links: [PDFAnnotation] = []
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
    private var cache: [(page: PDFPage, content: PageContent, blocks: [ContentTextBlock]?)] = []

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

    func content(of page: PDFPage) -> PageContent? {
        if let hit = cache.first(where: { $0.page === page }) { return hit.content }
        guard let data = page.dataRepresentation, let content = try? PageContent(data: data) else { return nil }
        cache = [(page, content, nil)] + cache.prefix(3)
        return content
    }

    func blocks(of page: PDFPage) -> [ContentTextBlock] {
        if let index = cache.firstIndex(where: { $0.page === page }), let blocks = cache[index].blocks { return blocks }
        guard let content = content(of: page), let index = cache.firstIndex(where: { $0.page === page }) else { return [] }
        let blocks = ContentTextLayout.blocks(content.glyphs)
        cache[index].blocks = blocks
        return blocks
    }

    @discardableResult
    func commit(_ data: Data?, on index: Int, name: String) -> PDFPage? {
        commit([PageEdit(index: index, data: data)], name: name)?.first
    }

    /// one undo step + one reload every page
    @discardableResult
    func commit(_ edits: [PageEdit], name: String) -> [PDFPage]? {
        let swaps = edits.compactMap { edit -> (old: PDFPage, data: [Data])? in
            guard let old = editor.document.page(at: edit.index), let data = edit.data else { return nil }
            return (old, [data])
        }
        guard !edits.isEmpty, swaps.count == edits.count else {
            NSSound.beep()
            return nil
        }
        return editor.replacePages(swaps, name: name) { pages in
            for (edit, page) in zip(edits, pages.flatMap(\.self)) where !edit.links.isEmpty {
                editor.remove(edit.links, from: page, name: name)
            }
        }?.flatMap(\.self)
    }

    private func _redaction(_ areas: [CGRect], on index: Int, text: Bool, style: RedactStyle) -> PageEdit? {
        guard let page = editor.document.page(at: index), let content = content(of: page),
              let data = try? Redactor.redact(content, areas: areas, style: style, text: text) else { return nil }
        let links = page.annotations.filter { link in
            link.type == "Link" && areas.contains { $0.insetBy(dx: -0.5, dy: -0.5).contains(link.bounds) }
        }
        return PageEdit(index: index, data: data, links: links)
    }

    @discardableResult
    func redact(_ areas: [Int: [CGRect]], text: Bool, style: RedactStyle? = nil) -> Int {
        let edits = areas.keys.sorted().compactMap { _redaction(areas[$0] ?? [], on: $0, text: text, style: style ?? redactStyle) }
        return commit(edits, name: String(localized: "Redact"))?.count ?? 0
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
        guard let page = editor.document.page(at: index), let content = content(of: page) else { return }
        switch clip {
        case let .images(source):
            let frame = source.images.reduce(CGRect.null) { $0.union($1.frame) }
            let target = frame.offsetBy(dx: point.x - frame.midX, dy: point.y - frame.midY).clamped(in: content.cropBox)
            let offset = CGPoint(x: target.midX - frame.midX, y: target.midY - frame.midY)
            guard let pasted = commit(try? ContentEditing.paste(source, by: offset, in: content), on: index, name: name),
                  let last = self.content(of: pasted)?.images.last else { return }
            image.select(last, on: pasted, index: index)
        case let .picture(picture, size):
            image.insert((picture, size), in: nil, at: point, index: index, name: name)
        case let .text(text, width, angle):
            let angle = angle ?? CGFloat(page.rotation) * .pi / 180
            let box = content.cropBox.applying(CGAffineTransform(rotationAngle: -angle))
            let wrap = ContentEditing.size(of: text, width: nil).width > box.width - 72 ? box.width - 72 : nil
            commit(
                try? ContentEditing.text(text, centeredAt: point, width: width ?? wrap, angle: angle, in: content),
                on: index,
                name: name
            )
        }
    }

    func pasteItems(on index: Int, at point: CGPoint) -> [NSMenuItem] {
        let items = [(false, String(localized: "Paste")), (true, String(localized: "Paste and Match Style"))]
        return items.filter { canPaste(matchingStyle: $0.0) }.map { plain, title in
            ActionItem(title) { [weak self] in self?.paste(matchingStyle: plain, at: (index, point)) }
        }
    }

    /// right and down on screen
    static func nudge(_ point: CGPoint, on page: PDFPage) -> CGPoint {
        let step = CGSize(width: 10, height: -10).applying(page.transform(for: .cropBox).inverted())
        return CGPoint(x: point.x + step.width, y: point.y + step.height)
    }

    static func isText(at hit: PageHit) -> Bool {
        let index = hit.page.characterIndex(at: hit.point)
        guard index >= 0, index != NSNotFound, index < hit.page.numberOfCharacters else { return false }
        return hit.page.characterBounds(at: index).insetBy(dx: -1, dy: -1).contains(hit.point)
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
    private let document: CGPDFDocument

    init?(_ data: Data?) {
        guard let data, let document = CGPDFDocument.open(data), document.numberOfPages > 0
        else { return nil }
        self.document = document
    }

    func draw(over area: CGRect, in context: CGContext) {
        guard let page = document.page(at: 1) else { return }
        context.saveGState()
        context.clip(to: area)
        context.setFillColor(.white)
        context.fill(area)
        context.drawPDFPage(page)
        context.restoreGState()
    }
}
