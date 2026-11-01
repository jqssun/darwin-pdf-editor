import AppKit
import PDFKit

@MainActor
final class FormFiller: FormFilling {
    private var editing: (inline: InlineEditor, widget: PDFAnnotation)?
    private var ring: (view: FocusRing, widget: PDFAnnotation)?

    var focused: PDFAnnotation? {
        editing?.widget ?? ring?.widget
    }

    func handle(_ hit: PageHit, editor: DocumentEditor) -> Bool {
        guard let widget = Self.widget(at: hit.point, on: hit.page) else {
            end(editor: editor)
            return false
        }
        activate(widget, editor: editor)
        return true
    }

    static func widget(at point: CGPoint, on page: PDFPage) -> PDFAnnotation? {
        page.annotations.last { $0.fieldKind != nil && !$0.isReadOnly && !$0.isHiddenWidget && $0.bounds.contains(point) }
    }

    func activate(_ widget: PDFAnnotation, editor: DocumentEditor) {
        guard let field = FormField(widget, in: editor.document) else { return }
        switch field.kind {
        case .text:
            _edit(widget, field: field, editor: editor)
        case .combo where widget.isEditableCombo:
            _edit(widget, field: field, editor: editor)
        case .checkbox, .radio:
            _focus(widget, editor: editor)
            set(field, states: field.toggled(widget), editor: editor)
        case .combo, .list:
            _focus(widget, editor: editor)
            _choose(widget, field: field, editor: editor)
        case .signature:
            _focus(widget, editor: editor)
            _signatureMenu(widget, editor: editor)
        case .push:
            end(editor: editor)
            _push(widget, editor: editor)
        }
    }

    func end(editor: DocumentEditor) {
        if let editing {
            editing.inline.commit()
        }
        if let ring {
            self.ring = nil
            editor.host?.unhost(ring.view)
        }
    }

    func set(_ field: FormField, to value: String, editor: DocumentEditor) {
        if field.isButton {
            return set(field, states: field.states(for: value), editor: editor)
        }
        let old = field.value
        let new = field.normalized(value)
        _perform(field, editor: editor, changed: new != old, change: { field.apply(new) }, revert: { field.apply(old) })
    }

    func set(_ field: FormField, states new: [Bool], editor: DocumentEditor) {
        let old = field.states
        _perform(field, editor: editor, changed: new != old, change: { field.restore(new) }, revert: { field.restore(old) })
    }

    private func _perform(
        _ field: FormField,
        editor: DocumentEditor,
        changed: Bool,
        change: @escaping () -> Void,
        revert: @escaping () -> Void
    ) {
        let pages = field.pages
        guard changed, let first = pages.first else { return }
        editor.perform(String(localized: "Fill Form"), on: first, change: { editor in
            change()
            pages.forEach(editor.redraw)
        }, revert: { editor in
            revert()
            pages.forEach(editor.redraw)
        })
    }

    func move(_ delta: Int, from widget: PDFAnnotation?, editor: DocumentEditor) {
        let order = Self.tabOrder(in: editor.document)
        guard !order.isEmpty else { return }
        let index = widget.flatMap { current in order.firstIndex { $0 === current } } ?? (delta > 0 ? -1 : 0)
        let next = order[(index + delta + order.count) % order.count]
        guard let field = FormField(next, in: editor.document) else { return }
        if field.kind == .text || (field.kind == .combo && next.isEditableCombo) {
            _edit(next, field: field, editor: editor)
        } else {
            _focus(next, editor: editor)
        }
    }

    static func tabOrder(in document: PDFDocument) -> [PDFAnnotation] {
        (0 ..< document.pageCount).compactMap { document.page(at: $0) }.flatMap { page in
            TabOrder.ordered(page.annotations.filter(\.isFillable), on: page)
        }
    }

    func reset(editor: DocumentEditor, names: [String]? = nil, exclude: Bool = false) {
        end(editor: editor)
        let document = editor.document
        let tree = FormTree(document: document)
        let fields = FormField.all(in: document).filter { field in
            guard field.kind != .push else { return false }
            guard let names else { return true }
            return names.contains(field.name) != exclude
        }
        let values = fields.compactMap { field -> (field: FormField, old: String, new: String)? in
            let old = field.value, new = tree.defaultValue(for: field)
            return field.kind == .signature || field.isButton || old == new ? nil : (field, old, new)
        }
        let buttons = fields.filter(\.isButton).compactMap { field -> (field: FormField, old: [Bool], new: [Bool])? in
            let new = field.states(for: tree.defaultValue(for: field))
            return field.states == new ? nil : (field, field.states, new)
        }
        let signed = fields.filter { $0.kind == .signature }.flatMap(\.widgets).filter { !SignaturePlacement.signatures(in: $0).isEmpty }
        let removed = signed.flatMap { widget in SignaturePlacement.signatures(in: widget).compactMap { annotation in widget.page.map { (
            page: $0,
            annotation: annotation
        ) } } }
        let unlocked = signed.compactMap { FormField($0, in: document) }.flatMap { SignaturePlacement.locks(for: $0, in: document) }
            .filter(\.isReadOnly)
        let pages =
            Array(Set(values.flatMap(\.field.pages) + buttons.flatMap(\.field.pages) + removed.map { document.index(for: $0.page) }))
        guard let first = pages.first else { return }
        editor.perform(String(localized: "Clear Form"), on: first, change: { editor in
            values.forEach { $0.field.apply($0.new) }
            buttons.forEach { $0.field.restore($0.new) }
            removed.forEach { $0.page.removeAnnotation($0.annotation) }
            unlocked.forEach { $0.isReadOnly = false }
            pages.forEach(editor.redraw)
        }, revert: { editor in
            values.forEach { $0.field.apply($0.old) }
            buttons.forEach { $0.field.restore($0.old) }
            removed.forEach { $0.page.addAnnotation($0.annotation) }
            unlocked.forEach { $0.isReadOnly = true }
            pages.forEach(editor.redraw)
        })
    }

    private func _edit(_ widget: PDFAnnotation, field: FormField, editor: DocumentEditor) {
        end(editor: editor)
        guard let host = editor.host, let page = widget.page else { return }
        let style: InlineEditor.Style = field.kind == .combo ? .combo(widget.choices ?? [])
            : widget.isPasswordField ? .secure : widget.isMultiline ? .multiline : .line
        let inline = InlineEditor(
            style: style,
            text: field.value,
            font: Self._font(widget),
            alignment: widget.alignment,
            rect: widget.bounds,
            page: editor.document.index(for: page),
            look: .form
        )
        inline.maxLength = widget.maximumLength
        inline.onEnd = { [weak self, weak editor, unowned inline] end in
            guard let self, let editor, editing?.inline === inline else { return }
            editing = nil
            let text = inline.text
            inline.close()
            if end != .cancel {
                set(field, to: text, editor: editor)
            }
            switch end {
            case .next: move(1, from: widget, editor: editor)
            case .previous: move(-1, from: widget, editor: editor)
            case .commit, .cancel: break
            }
        }
        editing = (inline, widget)
        inline.show(in: host)
    }

    private func _focus(_ widget: PDFAnnotation, editor: DocumentEditor) {
        end(editor: editor)
        guard let host = editor.host, let page = widget.page else { return }
        let view = FocusRing()
        view.onKey = { [weak self, weak editor] event in
            guard let self, let editor else { return false }
            return _key(event, widget: widget, editor: editor)
        }
        ring = (view, widget)
        host.host(view, over: widget.bounds.insetBy(dx: -2, dy: -2), page: editor.document.index(for: page))
        view.window?.makeFirstResponder(view)
        view.scrollToVisible(view.bounds)
    }

    private func _key(_ event: NSEvent, widget: PDFAnnotation, editor: DocumentEditor) -> Bool {
        switch event.keyCode {
        case 48:
            move(event.modifierFlags.contains(.shift) ? -1 : 1, from: widget, editor: editor)
        case 49, 36, 76:
            activate(widget, editor: editor)
        case 53:
            end(editor: editor)
        case 123, 126, 124, 125:
            guard widget.fieldKind == .radio, let field = FormField(widget, in: editor.document) else { return false }
            let group = Self.tabOrder(in: editor.document).filter { field.widgets.contains($0) }
            guard let index = group.firstIndex(where: { $0 === widget }) else { return false }
            let next = group[(index + ([123, 126].contains(event.keyCode) ? -1 : 1) + group.count) % group.count]
            _focus(next, editor: editor)
            set(field, states: field.toggled(next), editor: editor)
        default:
            return false
        }
        return true
    }

    private func _choose(_ widget: PDFAnnotation, field: FormField, editor: DocumentEditor) {
        let menu = NSMenu()
        let current = field.value
        for option in widget.choices ?? [] {
            menu.addItem(ActionItem(option, checked: option == current) { [weak self] in
                self?.set(field, to: option, editor: editor)
            })
        }
        _popUp(menu)
    }

    private func _signatureMenu(_ widget: PDFAnnotation, editor: DocumentEditor) {
        let menu = NSMenu()
        let store = SignatureStore.shared
        let window = ring?.view.window
        for signature in store.mine {
            menu.addItem(ActionItem("", image: signature.thumbnail(height: 28)) {
                SignaturePlacement.place(signature, type: .mine, into: widget, editor: editor)
            })
        }
        menu.addItem(ActionItem(String(localized: "Add signature")) {
            SignatureEditorPanel.run(in: window, type: .mine) { signature in
                store.add(signature)
                SignaturePlacement.place(signature, type: .mine, into: widget, editor: editor)
            }
        })
        menu.addItem(.separator())
        menu.addItem(ActionItem(String(localized: "Customer Signature")) {
            SignatureEditorPanel.run(in: window, type: .customer) { signature in
                SignaturePlacement.place(signature, type: .customer, into: widget, editor: editor)
            }
        })
        if !SignaturePlacement.signatures(in: widget).isEmpty {
            menu.addItem(.separator())
            menu.addItem(ActionItem(String(localized: "Clear")) {
                SignaturePlacement.clear(widget, editor: editor)
            })
        }
        _popUp(menu)
    }

    private func _popUp(_ menu: NSMenu) {
        guard let view = ring?.view, view.window != nil else { return }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: view.isFlipped ? view.bounds.maxY : 0), in: view)
    }

    private func _push(_ widget: PDFAnnotation, editor: DocumentEditor) {
        if let action = widget.action as? PDFActionResetForm {
            reset(editor: editor, names: action.fields, exclude: !action.fieldsIncludedAreCleared)
        } else {
            editor.follow(widget)
        }
    }

    private static func _font(_ widget: PDFAnnotation) -> NSFont {
        let font = widget.font ?? .systemFont(ofSize: 12)
        guard widget.daFontSize == 0 else { return font }
        let size = widget.isMultiline ? 12 : max(4, min(12, widget.bounds.height - 4))
        return NSFont(descriptor: font.fontDescriptor, size: size) ?? font
    }
}
