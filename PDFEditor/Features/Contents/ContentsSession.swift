import PDFKit
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

enum ContentsTool: Hashable, CaseIterable, Identifiable {
    case text, image, redact
    case scan(ScanTool)
    case headerFooter

    static var allCases: [ContentsTool] {
        [.text, .image, .redact] + ScanTool.allCases.map(Self.scan) + [.headerFooter]
    }

    var id: Self {
        self
    }

    var title: String {
        switch self {
        case .text: String(localized: "Text")
        case .image: String(localized: "Image")
        case .redact: String(localized: "Redact")
        case let .scan(tool): tool.title
        case .headerFooter: String(localized: "Header and Footer")
        }
    }

    var symbol: String {
        switch self {
        case .text: "character.cursor.ibeam"
        case .image: "photo"
        case .redact: "eye.slash"
        case let .scan(tool): tool.symbol
        case .headerFooter: "rectangle.portrait.topthird.inset.filled"
        }
    }
}

enum ContentsSettings {
    static let redactStyle = "PDFEditor.contents.redactStyle"
    static let style = "PDFEditor.contents.textStyle"
    static let lines = "PDFEditor.contents.textLines"

    static var defaultFontName: String {
        Locale.current.languageID == "ja" && PlatformFont(name: "HiraMinPro-W3", size: 12) != nil ? "HiraMinPro-W3" : "Helvetica"
    }
}

struct ContentTextStyle: Equatable {
    var font: PlatformFont
    var color: PlatformColor
    var alignment: NSTextAlignment

    var bold: Bool {
        font.isBold
    }

    var italic: Bool {
        font.isItalic
    }

    private struct _Saved: Codable {
        let font: String
        let size: Double
        let color: RGBA
        let alignment: TextAlign
    }

    static var stored: ContentTextStyle {
        let saved = UserDefaults.standard.data(forKey: ContentsSettings.style).flatMap { try? JSONDecoder().decode(_Saved.self, from: $0) }
        let font = saved.flatMap { PlatformFont(name: $0.font, size: $0.size) }
            ?? PlatformFont(name: ContentsSettings.defaultFontName, size: 12)
            ?? .systemFont(ofSize: 12)
        return ContentTextStyle(font: font, color: saved?.color.platform ?? .black, alignment: saved?.alignment.ns ?? .left)
    }

    func store() {
        let saved = _Saved(font: font.fontName, size: font.pointSize, color: RGBA(color), alignment: TextAlign(alignment))
        UserDefaults.standard.set(try? JSONEncoder().encode(saved), forKey: ContentsSettings.style)
    }

    var attributes: [NSAttributedString.Key: Any] {
        [.font: font, .foregroundColor: color, .paragraphStyle: NSParagraphStyle.default.aligned(alignment)]
    }
}

enum ContentTextChange {
    case family(String), size(CGFloat), bold(Bool), italic(Bool), color(PlatformColor), alignment(NSTextAlignment)

    func apply(to font: PlatformFont, scale: CGFloat = 1) -> PlatformFont {
        switch self {
        case let .family(name): font.converted(toFamily: name)
        case let .size(size): font.converted(toSize: size * scale)
        case let .bold(on): font.with(.boldFontMask, on)
        case let .italic(on): font.with(.italicFontMask, on)
        case .color, .alignment: font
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
final class ContentsSession: ObservableObject, EditorSession {
    static let mode = EditorMode.contents
    unowned let editor: DocumentEditor
    @Published var redactStyle: RedactStyle {
        didSet { UserDefaults.standard.set(redactStyle.rawValue, forKey: ContentsSettings.redactStyle) }
    }

    @Published var typing = ContentTextStyle.stored
    private(set) lazy var text = ContentTextTool(session: self)
    private(set) lazy var image = ContentImageTool(session: self)
    private(set) lazy var redact = RedactTool(session: self)
    private(set) lazy var scan = ScanEngine(editor: editor)
    private(set) lazy var headerFooter = HeaderFooterTool(editor: editor)
    private var cache: [(page: Page, content: PageContent, blocks: [ContentTextBlock]?)] = []
    private var revision = -1

    init(editor: DocumentEditor) {
        self.editor = editor
        redactStyle = RedactStyle(rawValue: UserDefaults.standard.integer(forKey: ContentsSettings.redactStyle)) ?? .blackout
    }

    func page(_ tool: ContentsTool) -> PageTool? {
        switch tool {
        case .text: text
        case .image: image
        case .redact: redact
        case let .scan(tool): scan.page(tool)
        case .headerFooter: headerFooter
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
            try self.edit(on: page, name: name, edit)
            return true
        } catch {
            Platform.beep()
            return false
        }
    }

    func edit(on page: Page, name: String, _ edit: (PageContent) throws -> Void) throws {
        try editor.perform(name) {
            guard let content = content(of: page) else { throw PDFFileReader.Unsupported() }
            try edit(content)
        }
    }

    @discardableResult
    func redact(_ areas: [Int: [CGRect]], text: Bool, style: RedactStyle? = nil) async -> Int {
        let doc = editor.doc
        let pages = Dictionary(areas.compactMap { index, rects in doc.page(at: index).map { ($0, rects) } }) { $0 + $1 }
        return await _redact(String(localized: "Redact")) { Redactor.redact(doc, areas: pages, style: style ?? redactStyle, text: text) }
    }

    var marks: [Annot] {
        editor.doc.pages.flatMap(\.annots).filter { $0.subtype == "Redact" }
    }

    @discardableResult
    func applyMarks() async -> Int {
        let marks = marks
        return await _redact(ContentsMenu.applyTitle) { try Redactor.apply(marks) }
    }

    private func _redact(_ name: String, _ body: () throws -> Int) async -> Int {
        if editor.doc.isSigned, await !_confirmSigned() { return 0 }
        let count = (try? editor.perform(name) {
            let count = try body()
            guard count > 0 else { throw CancellationError() }
            return count
        }) ?? 0
        if count == 0 { Platform.beep() }
        return count
    }

    private func _confirmSigned() async -> Bool {
        await Confirm.ask(
            String(localized: "Redact signed document?"),
            info: String(localized: "Its signatures will become invalid."),
            action: String(localized: "Redact"),
            on: editor.presenter
        )
    }

    func canPaste(matchingStyle: Bool) -> Bool {
        matchingStyle ? ContentClipboard.hasText : ContentClipboard.canRead
    }

    func paste(matchingStyle: Bool, at spot: (index: Int, point: CGPoint)? = nil) {
        guard let spot = spot ?? editor.host?.visibleCenter,
              let clip = matchingStyle ? ContentClipboard.plain(style: typing) : ContentClipboard.read()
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

    func pasteItems(on index: Int, at point: CGPoint) -> [MenuNode] {
        let items = [(false, String(localized: "Paste")), (true, String(localized: "Paste and Match Style"))]
        return items.filter { canPaste(matchingStyle: $0.0) }.map { plain, title in
            .action(title) { [weak self] in self?.paste(matchingStyle: plain, at: (index, point)) }
        }
    }

    static func nudge(_ point: CGPoint, on page: Page) -> CGPoint {
        let step = CGSize(width: 10, height: -10).applying(page.transform.inverted())
        return CGPoint(x: point.x + step.width, y: point.y + step.height)
    }
}

struct PageCover {
    private let page: CGPDFPage

    init?(_ page: Page, without edit: () throws -> Void) {
        guard let data = page.standalone(after: edit), let cover = CGPDFDocument.open(data)?.page(at: 1) else { return nil }
        self.page = cover
    }

    func draw(over area: CGRect, in context: CGContext) {
        context.saveGState()
        context.clip(to: area)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(area)
        context.drawPDFPage(page)
        context.restoreGState()
    }
}
