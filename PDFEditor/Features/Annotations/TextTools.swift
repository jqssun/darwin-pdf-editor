#if os(macOS)
import AppKit
#else
import UIKit
#endif

@MainActor
class InlineTool: ObservableObject {
    let settings: AnnotationsSettings
    @Published private(set) var field: InlineEditor?
    private var endedAt: TimeInterval?

    init(settings: AnnotationsSettings) {
        self.settings = settings
    }

    var cursor: Cursor {
        .iBeam
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        if finish(hit) { return }
        guard hit.event.timestamp == 0 || endedAt.map({ hit.event.timestamp > $0 }) != false else { return }
        open(hit, editor: editor)
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {}

    func end(_ hit: PageHit, editor: DocumentEditor) {}

    func deactivate(editor: DocumentEditor) {
        field?.commit()
    }

    func finish(_ hit: PageHit) -> Bool {
        guard let field else { return false }
        if hit.event.clickCount == 1 { field.commit() }
        return true
    }

    func open(_ hit: PageHit, editor: DocumentEditor) {}

    func edit(_ inline: InlineEditor, editor: DocumentEditor, selecting: Bool = true, commit: @escaping (InlineEditor) -> Void) {
        guard let host = editor.host else { return }
        inline.onEnd = { [weak self, unowned inline] _ in
            inline.close()
            self?.field = nil
            #if os(macOS)
            self?.endedAt = NSApp.currentEvent?.timestamp
            #else
            self?.endedAt = ProcessInfo.processInfo.systemUptime
            #endif
            commit(inline)
        }
        inline.onSelect = { [weak self] in self?.selected() }
        field = inline
        inline.show(in: host, selecting: selecting)
    }

    func selected() {
        objectWillChange.send()
    }
}

@MainActor
final class TextBoxTool: InlineTool, AnnotatingTool {
    let kind: ToolKind
    private var editing: Annot?
    private var shown: ToolParams?

    init(_ kind: ToolKind = .text, settings: AnnotationsSettings) {
        self.kind = kind
        super.init(settings: settings)
    }

    var button: AnnotationsTool {
        .text
    }

    var params: ToolKind? {
        kind
    }

    override var cursor: Cursor {
        _dated ? .crosshair : .iBeam
    }

    private var _dated: Bool {
        kind == .typewriter && settings.insertsDate
    }

    var format: ToolParams {
        guard let field else { return settings[kind] }
        var params = ToolParams(field.typing, base: settings[kind])
        params.fill = field.background.map(RGBA.init) ?? .clear
        params.blend = editing?.blend ?? params.blend
        return params
    }

    override func selected() {
        let next = format
        guard next != shown else { return }
        shown = next
        objectWillChange.send()
    }

    func format(_ next: ToolParams, editor: DocumentEditor) {
        let old = format
        guard let field else {
            settings[kind] = next
            return
        }
        defer { selected() }
        field.restyle(paragraphs: next.alignment != old.alignment) { next.restyle($0, from: old) }
        field.background = next.fill.platform
        guard let editing else {
            settings[kind] = next
            return
        }
        guard next.fill != old.fill || next.blend != old.blend else { return }
        Properties.change(editing, editor: editor) {
            if next.fill != old.fill { $0.fill = next.fill.visible ? next.fill : nil }
            $0.blend = next.blend
        }
    }

    override func open(_ hit: PageHit, editor: DocumentEditor) {
        let page = hit.page
        let params = settings[kind]
        let existing = hit.annotation { $0.subtype == "FreeText" }
        let typing = params.attributes
        let text = existing?.attributedText
            ?? NSAttributedString(string: _dated ? DatePresets.string(Date(), format: settings.dateFormat) : "", attributes: typing)
        let rect = existing.map { $0.inner.turned($0.rotation) } ?? FreeTextLayout.fit(
            text,
            typing: typing,
            topLeft: CGPoint(x: hit.point.x, y: hit.point.y + params.fontSize / 2 + FreeTextLayout.inset),
            maxWidth: page.cropBox.maxX - hit.point.x
        )
        let inline = InlineEditor(
            style: .rich,
            text: "",
            font: params.platformFont,
            rect: rect,
            page: hit.index,
            look: .freeText(color: params.color.platform, background: (existing.map { $0.fill ?? .clear } ?? params.fill).platform)
        )
        inline.rich = text
        inline.typing = text.length > 0 ? text.attributes(at: 0, effectiveRange: nil) : typing
        let maxWidth = page.cropBox.maxX - rect.minX
        inline.resize = { FreeTextLayout.fit($0, typing: $1, topLeft: CGPoint(x: rect.minX, y: rect.maxY), maxWidth: maxWidth) }
        editing = existing
        editor.redraw(page: hit.index)
        edit(inline, editor: editor) { [weak self, weak editor] inline in
            guard let self, let editor else { return }
            editing = nil
            commit(inline.rich, rect: inline.rect, on: page, existing: existing, editor: editor)
            page.index.map(editor.redraw(page:))
        }
    }

    func hides(_ annotation: Annot) -> Bool {
        annotation == editing
    }

    @discardableResult
    func commit(_ text: NSAttributedString, rect: CGRect, on page: Page, existing: Annot?, editor: DocumentEditor) -> Annot? {
        let empty = text.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard let existing else {
            guard !empty else { return nil }
            let annot = Self.make(text, rect: rect, kind: kind, params: settings[kind], on: page, in: editor.doc, author: settings.author)
            AnnotationArt.refresh(annot)
            editor.add([annot], to: page, name: _dated ? String(localized: "Insert Date") : kind.name)
            editor.pick([annot])
            return annot
        }
        if empty {
            editor.remove([existing], name: String(localized: "Delete"))
            return nil
        }
        Properties.change(existing, editor: editor, name: String(localized: "Edit Text")) {
            $0.attributedText = text
            $0.inner = rect.turned($0.rotation).clamped(in: page.cropBox)
        }
        editor.pick([existing])
        return existing
    }

    static func make(_ text: NSAttributedString, rect: CGRect, kind: ToolKind, params: ToolParams, on page: Page, in doc: Doc, author: String) -> Annot {
        let annot = Annot.make("FreeText", rect: rect.clamped(in: page.cropBox), in: doc, author: author)
        annot.intent = kind.intent
        annot.attributedText = text
        annot.stroke = params.color
        annot.fill = params.fill
        annot.blend = params.blend
        annot.setBorder(width: 0)
        return annot
    }
}

@MainActor
final class NoteTool: InlineTool, AnnotatingTool {
    static let size: CGFloat = 18
    static let popupSize = CGSize(width: 180, height: 120)
    static let flags: Annot.Flags = [.print, .noZoom, .noRotate]

    var button: AnnotationsTool {
        .note
    }

    var params: ToolKind? {
        .note
    }

    override var cursor: Cursor {
        .crosshair
    }

    override func open(_ hit: PageHit, editor: DocumentEditor) {
        open(hit.annotation { $0.subtype == "Text" }, at: hit.point, on: hit.page, editor: editor)
    }

    func open(_ note: Annot?, at point: CGPoint, on page: Page, editor: DocumentEditor) {
        let inline = InlineEditor(
            style: .multiline,
            text: note?.contents ?? "",
            font: .standard,
            rect: Self.popupRect(beside: note?.rect ?? Self.noteRect(at: point), in: page.cropBox),
            page: page.index ?? 0,
            look: .freeText(color: .black, background: RGBA.noteBackground.platform)
        )
        edit(inline, editor: editor) { [weak self, weak editor] inline in
            guard let self, let editor else { return }
            commit(inline.text, at: point, on: page, existing: note, editor: editor)
        }
    }

    func commit(_ text: String, at point: CGPoint, on page: Page, existing: Annot?, editor: DocumentEditor) {
        let empty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if let existing {
            guard !empty || existing.subtype != "Text" else { return editor.remove([existing], name: String(localized: "Delete")) }
            Properties.change(existing, editor: editor, name: String(localized: "Edit Note")) { $0.contents = empty ? nil : text }
            return editor.pick([existing])
        }
        guard !empty else { return }
        let note = Self.make(text, at: point, params: settings[.note], on: page, in: editor.doc, author: settings.author)
        AnnotationArt.refresh(note)
        editor.add([note], to: page, name: ToolKind.note.name)
        editor.pick([note])
    }

    static func make(_ text: String, at point: CGPoint, params: ToolParams, on page: Page, in doc: Doc, author: String) -> Annot {
        let rect = noteRect(at: point)
        let note = Annot.make("Text", rect: rect, in: doc, author: author)
        note.contents = text
        note.icon = params.icon
        note.stroke = params.color
        note.blend = params.blend
        note.flags = flags
        let popup = Annot.make("Popup", rect: popupRect(beside: rect, in: page.cropBox), in: doc)
        popup["Parent"] = note.ref
        popup.isOpen = false
        note["Popup"] = popup.ref
        return note
    }

    static func noteRect(at point: CGPoint) -> CGRect {
        CGRect(x: point.x - size / 2, y: point.y - size / 2, width: size, height: size)
    }

    static func popupRect(beside rect: CGRect, in crop: CGRect) -> CGRect {
        var x = rect.maxX
        if x + popupSize.width > crop.maxX { x = rect.minX - popupSize.width }
        x = min(max(x, crop.minX), crop.maxX - popupSize.width)
        let y = min(max(rect.maxY - popupSize.height, crop.minY), crop.maxY - popupSize.height)
        return CGRect(origin: CGPoint(x: x, y: y), size: popupSize)
    }
}

enum DatePresets {
    static func formats(locale: Locale = .current) -> [String] {
        [DateFormatter.Style.long, .medium, .short].map { style in
            let formatter = DateFormatter()
            formatter.locale = locale
            formatter.dateStyle = style
            formatter.timeStyle = .none
            return formatter.dateFormat
        }
    }

    static func string(_ date: Date, format: String, locale: Locale = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.dateFormat = format
        return formatter.string(from: date)
    }
}

extension InlineEditor.Look {
    static func freeText(color: PlatformColor, background: PlatformColor?) -> Self {
        Self(color: color, background: background, inset: CGSize(width: FreeTextLayout.inset, height: FreeTextLayout.inset))
    }
}
