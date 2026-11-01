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
    static let tool = "PDFEditor.edit.tool"
    static let redactStyle = "PDFEditor.edit.redactStyle"
    static let linkType = "PDFEditor.edit.linkType"
    static let fontName = "PDFEditor.edit.contentTextFontName"
    static let fontSize = "PDFEditor.edit.contentTextFontSize"
    static let color = "PDFEditor.edit.contentTextColor"
    static let alignment = "PDFEditor.edit.contentTextAlignment"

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

    static var stored: ContentTextStyle {
        let defaults = UserDefaults.standard
        let size = defaults.double(forKey: EditSettings.fontSize)
        let name = defaults.string(forKey: EditSettings.fontName) ?? EditSettings.defaultFontName
        let font = NSFont(name: name, size: size > 0 ? size : 12) ?? NSFont(name: EditSettings.defaultFontName, size: 12) ??
            .systemFont(ofSize: 12)
        let color = defaults.data(forKey: EditSettings.color).flatMap { try? NSKeyedUnarchiver.unarchivedObject(
            ofClass: NSColor.self,
            from: $0
        ) }
        return ContentTextStyle(
            font: font,
            color: color ?? .black,
            alignment: NSTextAlignment(rawValue: defaults.integer(forKey: EditSettings.alignment)) ?? .left
        )
    }

    func store() {
        let defaults = UserDefaults.standard
        defaults.set(font.fontName, forKey: EditSettings.fontName)
        defaults.set(Double(font.pointSize), forKey: EditSettings.fontSize)
        defaults.set(try? NSKeyedArchiver.archivedData(withRootObject: color, requiringSecureCoding: true), forKey: EditSettings.color)
        defaults.set(alignment.rawValue, forKey: EditSettings.alignment)
    }

    var attributes: [NSAttributedString.Key: Any] {
        let style = NSMutableParagraphStyle()
        style.alignment = alignment
        return [.font: font, .foregroundColor: color, .paragraphStyle: style]
    }
}

enum ContentTextChange {
    case family(String), size(CGFloat), bold(Bool), italic(Bool), color(NSColor), alignment(NSTextAlignment)

    func apply(to font: NSFont, scale: CGFloat = 1) -> NSFont {
        let manager = NSFontManager.shared
        switch self {
        case let .family(name): return manager.convert(font, toFamily: name)
        case let .size(size): return manager.convert(font, toSize: size * scale)
        case let .bold(on): return on ? manager.convert(font, toHaveTrait: .boldFontMask) : manager.convert(
                font,
                toNotHaveTrait: .boldFontMask
            )
        case let .italic(on): return on ? manager.convert(font, toHaveTrait: .italicFontMask) : manager.convert(
                font,
                toNotHaveTrait: .italicFontMask
            )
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
final class EditSession: ObservableObject {
    let editor: DocumentEditor
    @Published private(set) var tool: EditTool
    @Published var redactStyle: RedactStyle {
        didSet { UserDefaults.standard.set(redactStyle.rawValue, forKey: EditSettings.redactStyle) }
    }

    @Published var typing = ContentTextStyle.stored
    var pasteboard = NSPasteboard.general
    private(set) lazy var text = ContentTextTool(session: self)
    private(set) lazy var image = ContentImageTool(session: self)
    private(set) lazy var link = LinkTool(session: self)
    private(set) lazy var redact = RedactTool(session: self)
    private var cache: [(page: PDFPage, content: PageContent, blocks: [ContentTextBlock]?)] = []

    init(editor: DocumentEditor) {
        self.editor = editor
        tool = EditTool(rawValue: UserDefaults.standard.string(forKey: EditSettings.tool) ?? "") ?? .text
        redactStyle = RedactStyle(rawValue: UserDefaults.standard.integer(forKey: EditSettings.redactStyle)) ?? .blackout
    }

    var active: PageTool {
        switch tool {
        case .text: text
        case .image: image
        case .link: link
        case .redact: redact
        }
    }

    func choose(_ next: EditTool) {
        tool = next
        UserDefaults.standard.set(next.rawValue, forKey: EditSettings.tool)
        editor.use(active)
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
        let sources = edits.compactMap { $0.data.flatMap(PDFDocument.init(data:)) }
        let pages = sources.compactMap { $0.page(at: 0) }
        guard !edits.isEmpty, pages.count == edits.count, editor.document.allowsDocumentAssembly else {
            NSSound.beep()
            return nil
        }
        let swaps = zip(edits, pages).compactMap { edit, page in editor.document.page(at: edit.index).map { (old: $0, new: [page]) } }
        withExtendedLifetime(sources) {
            let undo = editor.undoManager
            undo.beginUndoGrouping()
            editor.replacePages(swaps, name: name)
            for (edit, page) in zip(edits, pages) where !edit.links.isEmpty {
                editor.perform(
                    name,
                    on: edit.index,
                    change: { _ in edit.links.forEach(page.removeAnnotation) },
                    revert: { _ in edit.links.forEach(page.addAnnotation) }
                )
            }
            undo.setActionName(name)
            undo.endUndoGrouping()
        }
        return pages
    }

    func redaction(_ areas: [CGRect], on index: Int, text: Bool, style: RedactStyle? = nil) -> PageEdit? {
        guard let page = editor.document.page(at: index), let content = content(of: page),
              let data = try? Redactor.redact(content, areas: areas, style: style ?? redactStyle, text: text) else { return nil }
        let links = page.annotations.filter { link in
            link.type == "Link" && areas.contains { $0.insetBy(dx: -0.5, dy: -0.5).contains(link.bounds) }
        }
        return PageEdit(index: index, data: data, links: links)
    }

    @discardableResult
    func redact(_ areas: [CGRect], on index: Int, text: Bool, style: RedactStyle? = nil) -> Bool {
        redaction(areas, on: index, text: text, style: style).flatMap { commit([$0], name: String(localized: "Redact")) } != nil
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
        if case .text = clip {} else { choose(.image) }
        guard let page = editor.document.page(at: index), let content = content(of: page) else { return }
        switch clip {
        case let .images(source):
            let frame = source.images.reduce(CGRect.null) { $0.union($1.frame) }
            let target = ContentEditing.clamped(frame.offsetBy(dx: point.x - frame.midX, dy: point.y - frame.midY), in: content.cropBox)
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

/// page minus edited content, drawn over originals
struct PageCover {
    private let document: CGPDFDocument

    init?(_ data: Data?) {
        guard let data, let document = CGDataProvider(data: data as CFData).flatMap(CGPDFDocument.init), document.numberOfPages > 0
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
