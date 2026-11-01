import AppKit
import PDFKit

@MainActor
class InlineTool: ObservableObject {
    let settings: AnnotateSettings
    @Published private(set) var field: InlineEditor?
    private var endedAt: TimeInterval?

    init(settings: AnnotateSettings) {
        self.settings = settings
    }

    var cursor: NSCursor {
        .iBeam
    }

    func begin(_ hit: PageHit, editor: DocumentEditor) {
        if let field {
            field.commit()
            return
        }
        guard hit.event.timestamp == 0 || hit.event.timestamp != endedAt else { return }
        open(hit, editor: editor)
    }

    func drag(_ hit: PageHit, editor: DocumentEditor) {}

    func end(_ hit: PageHit, editor: DocumentEditor) {}

    func deactivate(editor: DocumentEditor) {
        field?.commit()
    }

    func open(_ hit: PageHit, editor: DocumentEditor) {}

    func edit(_ inline: InlineEditor, editor: DocumentEditor, commit: @escaping (InlineEditor) -> Void) {
        guard let host = editor.host else { return }
        inline.onEnd = { [weak self, unowned inline] _ in
            inline.close()
            self?.field = nil
            self?.endedAt = NSApp.currentEvent?.timestamp
            commit(inline)
        }
        inline.onSelect = { [weak self] in self?.objectWillChange.send() }
        field = inline
        inline.show(in: host)
    }
}

/// run everything through one free text controller with separate defaults
@MainActor
final class TextBoxTool: InlineTool, AnnotatingTool {
    let kind: ToolKind
    private weak var editing: PDFAnnotation?

    init(_ kind: ToolKind = .text, settings: AnnotateSettings) {
        self.kind = kind
        super.init(settings: settings)
    }

    var button: AnnotateTool {
        .text
    }

    var params: ToolKind? {
        kind
    }

    override var cursor: NSCursor {
        kind == .date ? .crosshair : .iBeam
    }

    var format: ToolParams {
        guard let field else { return settings[kind] }
        var params = ToolParams(field.typing, base: settings[kind])
        params.fill = field.background.map(RGBA.init) ?? .clear
        return params
    }

    func format(_ next: ToolParams, editor: DocumentEditor) {
        let old = format
        guard let field else {
            settings[kind] = next
            return
        }
        field.restyle(paragraphs: next.alignment != old.alignment) { next.restyle($0, from: old) }
        field.background = next.fill.ns
        // new boxes also update tool defaults, existing ones only change themselves
        guard let editing else {
            settings[kind] = next
            return
        }
        settings[kind].custom = next.custom
        settings[kind].fillCustom = next.fillCustom
        if next.fill != old.fill {
            Properties.change(editing, editor: editor) { $0.fill = next.fill.visible ? next.fill : nil }
        }
    }

    override func open(_ hit: PageHit, editor: DocumentEditor) {
        let page = hit.page
        let params = settings[kind]
        let existing = page.annotations.last { $0.type == "FreeText" && $0.bounds.contains(hit.point) }
        let typing = params.attributes
        let text = existing?.richText
            ?? NSAttributedString(string: kind == .date ? DatePresets.string(Date(), format: DatePresets.format) : "", attributes: typing)
        let rect = existing.map { $0.bounds.turned($0.rotation) } ?? FreeTextLayout.fit(
            text,
            typing: typing,
            topLeft: CGPoint(x: hit.point.x, y: hit.point.y + params.fontSize / 2 + FreeTextLayout.inset),
            maxWidth: page.bounds(for: .cropBox).maxX - hit.point.x
        )
        let inline = InlineEditor(
            style: .rich,
            text: "",
            font: params.nsFont,
            rect: rect,
            page: hit.index,
            look: .freeText(color: params.color.ns, background: (existing.map { $0.fill ?? .clear } ?? params.fill).ns)
        )
        inline.rich = text
        inline.typing = text.length > 0 ? text.attributes(at: 0, effectiveRange: nil) : typing
        let maxWidth = page.bounds(for: .cropBox).maxX - rect.minX
        inline.resize = { FreeTextLayout.fit($0, typing: $1, topLeft: CGPoint(x: rect.minX, y: rect.maxY), maxWidth: maxWidth) }
        editing = existing
        editor.redraw(page: hit.index)
        edit(inline, editor: editor) { [weak self, weak editor] inline in
            guard let self, let editor else { return }
            editing = nil
            commit(inline.rich, rect: inline.rect, on: page, existing: existing, editor: editor)
            editor.redraw(page: editor.document.index(for: page))
        }
    }

    func hides(_ annotation: PDFAnnotation) -> Bool {
        annotation === editing
    }

    @discardableResult
    func commit(
        _ text: NSAttributedString,
        rect: CGRect,
        on page: PDFPage,
        existing: PDFAnnotation?,
        editor: DocumentEditor
    ) -> PDFAnnotation? {
        let index = editor.document.index(for: page)
        let empty = text.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard let existing else {
            guard !empty else { return nil }
            let params = settings[kind]
            let annotation = StyledAnnotation(.freeText, bounds: rect, author: settings.author)
            annotation.richText = text
            annotation.stroke = params.color
            annotation.fill = params.fill
            Annotate.add([annotation], to: page, index: index, name: kind.name, editor: editor)
            return annotation
        }
        if empty {
            editor.perform(
                String(localized: "Delete"),
                on: index,
                change: { _ in page.removeAnnotation(existing) },
                revert: { _ in page.addAnnotation(existing) }
            )
            return nil
        }
        Properties.change(existing, editor: editor, name: String(localized: "Edit Text")) {
            $0.richText = text
            $0.bounds = rect.turned($0.rotation)
        }
        return existing
    }
}

@MainActor
final class NoteTool: InlineTool, AnnotatingTool {
    static let size: CGFloat = 18
    static let popupSize = CGSize(width: 180, height: 120)
    static let flags = 28

    var button: AnnotateTool {
        .note
    }

    var params: ToolKind? {
        .note
    }

    override var cursor: NSCursor {
        .crosshair
    }

    override func open(_ hit: PageHit, editor: DocumentEditor) {
        let page = hit.page
        let existing = page.annotations.last { $0.type == "Text" && $0.bounds.contains(hit.point) }
        let point = existing.map { CGPoint(x: $0.bounds.midX, y: $0.bounds.midY) } ?? hit.point
        let rect = Self.popupRect(beside: Self.noteRect(at: point), in: page.bounds(for: .cropBox))
        let font = NSFont(name: "Helvetica", size: 12) ?? .systemFont(ofSize: 12)
        let inline = InlineEditor(
            style: .multiline,
            text: existing?.contents ?? "",
            font: font,
            rect: rect,
            page: hit.index,
            look: .freeText(color: .black, background: Palette.noteBackground.ns)
        )
        edit(inline, editor: editor) { [weak self, weak editor] inline in
            guard let self, let editor else { return }
            commit(inline.text, at: point, on: page, existing: existing, editor: editor)
        }
    }

    @discardableResult
    func commit(_ text: String, at point: CGPoint, on page: PDFPage, existing: PDFAnnotation?, editor: DocumentEditor) -> PDFAnnotation? {
        if let existing {
            Properties.change(existing, editor: editor, name: String(localized: "Edit Note")) { $0.contents = text }
            return existing
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let rect = Self.noteRect(at: point)
        let note = StyledAnnotation(.text, bounds: rect, author: settings.author)
        note.contents = text
        note.iconType = .comment
        note.color = settings[.note].color.ns
        note.setValue(NSNumber(value: Self.flags), forAnnotationKey: .flags)
        let popup = PDFAnnotation(
            bounds: Self.popupRect(beside: rect, in: page.bounds(for: .cropBox)),
            forType: .popup,
            withProperties: nil
        )
        popup.isOpen = false
        editor.perform(ToolKind.note.name, on: editor.document.index(for: page), change: { _ in
            page.addAnnotation(note)
            page.addAnnotation(popup)
            note.popup = popup
        }, revert: { _ in
            page.removeAnnotation(popup)
            page.removeAnnotation(note)
        })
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

extension InlineEditor.Look {
    static func freeText(color: NSColor, background: NSColor?) -> Self {
        Self(color: color, background: background, inset: CGSize(width: FreeTextLayout.inset, height: FreeTextLayout.inset))
    }
}
