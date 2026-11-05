#if os(macOS)
import AppKit
#else
import SwiftUI
#endif

extension DocumentEditor {
    func fill(_ name: String = String(localized: "Fill Form"), _ body: () -> Void) {
        guard !store.isRecording else { return body() }
        perform(name) {
            body()
            FieldAppearance.refresh(changedIn: doc) { [formFiller] in formFiller.shown($0) }
        }
    }
}

@MainActor
final class FormFiller {
    let doc: Doc
    let scripts: FormScripts?
    let signing: DigitalSigning
    let notice: XFAForm.Notice?
    private var editing: (inline: InlineEditor, widget: Annot)?
    private var ring: (view: PlatformView, widget: Annot)?
    private var secrets: [Field: String] = [:]

    init(doc: Doc) {
        self.doc = doc
        doc.store.begin()
        let scripts = FormScripts(doc: doc)
        self.scripts = scripts
        notice = XFAForm.open(doc)
        FieldAppearance.prepare(doc) { scripts?.display($0) }
        _ = doc.store.end()
        doc.preparers.append { FieldAppearance.flag($0) }
        signing = DigitalSigning(doc: doc)
    }

    var focused: Annot? {
        editing?.widget ?? ring?.widget
    }

    func shown(_ field: Field) -> String? {
        secrets[field] ?? scripts?.display(field)
    }

    func handle(_ hit: PageHit, editor: DocumentEditor) -> Bool {
        guard let widget = Self.widget(at: hit.point, on: hit.page) else {
            end(editor: editor)
            return false
        }
        scripts?.mouseDown(widget, editor: editor)
        activate(widget, editor: editor)
        return true
    }

    static func widget(at point: CGPoint, on page: Page) -> Annot? {
        let top = page.annots.last { $0.rect.contains(point) && ($0.isActive || PointerTool.selectable($0)) }
        return top?.isActive == true ? top : nil
    }

    func activate(_ widget: Annot, editor: DocumentEditor) {
        let field = widget.field
        switch field.kind {
        case .text:
            _edit(widget, field: field, editor: editor)
        case .combo:
            _combo(widget, field: field, editor: editor)
        case .checkbox, .radio:
            _focus(widget, editor: editor)
            set(field, states: field.toggled(widget), editor: editor)
        case .list:
            _pick(widget, field: field, editor: editor)
        case .signature:
            _focus(widget, editor: editor)
            _signatureMenu(widget, editor: editor)
        case .push:
            end(editor: editor)
            _push(widget, editor: editor)
        case nil:
            return
        }
        scripts?.mouseUp(widget, editor: editor)
    }

    func press(_ widget: Annot, editor: DocumentEditor) {
        end(editor: editor)
        scripts?.mouseDown(widget, editor: editor)
    }

    func end(editor: DocumentEditor) {
        if let editing {
            editing.inline.commit()
        }
        if let ring {
            self.ring = nil
            editor.host?.unhost(ring.view)
            scripts?.blur(ring.widget, editor: editor)
        }
    }

    func set(_ field: Field, to value: String, editor: DocumentEditor) {
        if field.isButton {
            return set(field, states: field.states(for: value), editor: editor)
        }
        let new = field.normalized(value)
        if field.isSecret {
            secrets[field] = new
            return editor.fill {
                field.fill(new)
                FieldAppearance.refresh(field, text: new)
            }
        }
        if let scripts { return scripts.commit(field, value: new, editor: editor) }
        editor.fill { field.fill(new) }
    }

    func set(_ field: Field, states new: [Bool], editor: DocumentEditor) {
        if let scripts { return scripts.check(field, states: new, editor: editor) }
        editor.fill { field.set(states: new) }
    }

    func set(_ field: Field, selection new: [Int], editor: DocumentEditor) {
        editor.fill { field.select(new) }
    }

    func move(_ delta: Int, from widget: Annot?, editor: DocumentEditor) {
        let order = Self.tabOrder(in: doc)
        guard !order.isEmpty else { return }
        let index = widget.flatMap { order.firstIndex(of: $0) } ?? (delta > 0 ? -1 : 0)
        let next = order[(index + delta + order.count) % order.count]
        let field = next.field
        switch field.kind {
        case .text: _edit(next, field: field, editor: editor)
        case .combo: _combo(next, field: field, editor: editor)
        default: _focus(next, editor: editor)
        }
    }

    static func tabOrder(in doc: Doc) -> [Annot] {
        doc.pages.flatMap { page in
            TabOrder.ordered(page.annots.filter(\.isFillable), on: page)
        }
    }

    func reset(editor: DocumentEditor, action: [String: PDFValue]? = nil) {
        end(editor: editor)
        let store = doc.store
        let listed = action?["Fields"].map { store.array($0) }
        let exclude = (store.resolve(action?["Flags"]).int ?? 0) & 1 != 0
        let fields = doc.fields.filter { field in
            guard field.kind != nil, field.kind != .push else { return false }
            guard let listed else { return true }
            return Self._lists(listed, field, store: store) != exclude
        }
        editor.fill(String(localized: "Clear Form")) {
            for field in fields {
                guard field.kind == .signature else {
                    field.reset()
                    if secrets.removeValue(forKey: field) != nil { FieldAppearance.refresh(field) }
                    continue
                }
                let placed = field.widgets.flatMap { SignaturePlacement.signatures(in: $0) }
                guard !placed.isEmpty else { continue }
                editor.remove(placed, name: String(localized: "Clear Form"))
                field.locked.forEach { $0.flags.remove(.readOnly) }
            }
            scripts?.recalculate(editor: editor)
        }
    }

    private static func _lists(_ listed: [PDFValue], _ field: Field, store: PDFStore) -> Bool {
        var chain: [Field] = []
        var current: Field? = field
        while let node = current, chain.count < 64 {
            chain.append(node)
            current = node.parent
        }
        return listed.contains { item in
            if let num = item.ref { return chain.contains { $0.num == num } }
            guard let name = store.resolve(item).text else { return false }
            return field.name == name || field.name.hasPrefix(name + ".")
        }
    }

    private func _edit(_ widget: Annot, field: Field, editor: DocumentEditor) {
        end(editor: editor)
        guard let host = editor.host, let index = widget.page?.index else { return }
        scripts?.focus(widget, editor: editor)
        let flags = field.flags
        let style: InlineEditor.Style = flags.contains(.password) ? .secure : flags.contains(.multiline) ? .multiline : .line
        let text = secrets[field] ?? field.string
        let inline = InlineEditor(
            style: style,
            text: text,
            font: FieldAppearance.font(for: widget, text: text),
            alignment: FieldAppearance.alignment(of: widget),
            rect: widget.rect,
            page: index,
            look: .form
        )
        inline.maxLength = field.maxLength ?? 0
        inline.filter = scripts?.keystrokes(field)
        inline.onEnd = { [weak self, weak editor, unowned inline] end in
            guard let self, let editor, editing?.inline === inline else { return }
            editing = nil
            let text = inline.text
            inline.close()
            if end != .cancel {
                set(field, to: text, editor: editor)
            }
            scripts?.blur(widget, editor: editor)
            switch end {
            case .next: move(1, from: widget, editor: editor)
            case .previous: move(-1, from: widget, editor: editor)
            case .commit, .cancel: break
            }
        }
        #if os(iOS)
        inline.accessory = _bar(editor) { [weak inline] in _ = inline?.command($0, multiline: false) }
        #endif
        editing = (inline, widget)
        inline.show(in: host)
    }

    private func _combo(_ widget: Annot, field: Field, editor: DocumentEditor) {
        end(editor: editor)
        let options = field.options
        guard let host = editor.host, let index = widget.page?.index, !options.isEmpty || !field.string.isEmpty else { return }
        scripts?.focus(widget, editor: editor)
        let current = options.firstIndex { $0.export == field.string }
        let font = FieldAppearance.declaredFont(for: widget)
        let inline = InlineEditor(
            style: .combo(options.isEmpty ? [field.string] : options.map(\.display)),
            text: current.map { options[$0].display } ?? field.string,
            font: font,
            rect: Self._comboFrame(widget.rect, font: font),
            page: index,
            look: .form
        )
        inline.choose(current)
        inline.inert = true
        // v holds export value
        inline.onPick = { [weak self, weak editor] row in
            guard let self, let editor, options.indices.contains(row) else { return }
            set(field, to: options[row].export, editor: editor)
        }
        inline.onEnd = { [weak self, weak editor, unowned inline] _ in
            guard let self, let editor, editing?.inline === inline else { return }
            editing = nil
            inline.close()
            scripts?.blur(widget, editor: editor)
        }
        editing = (inline, widget)
        inline.show(in: host)
    }

    private static func _comboFrame(_ widget: CGRect, font: PlatformFont) -> CGRect {
        #if os(iOS)
        return widget
        #else
        let probe = NSComboBox(frame: NSRect(x: 0, y: 0, width: 100, height: 22))
        probe.font = font
        probe.controlSize = .regular
        guard let cell = probe.cell as? NSComboBoxCell else { return widget.insetBy(dx: -8, dy: -3) }
        let title = cell.titleRect(forBounds: probe.bounds)
        let below = probe.isFlipped ? probe.bounds.height - title.maxY : title.minY
        return CGRect(
            x: widget.minX - title.minX,
            y: widget.minY - below,
            width: widget.width + 100 - title.width,
            height: widget.height + 22 - title.height
        )
        #endif
    }

    private func _focus(_ widget: Annot, editor: DocumentEditor) {
        end(editor: editor)
        guard let host = editor.host, let index = widget.page?.index else { return }
        let view = FocusRing()
        view.onCommand = _commands(widget, editor: editor)
        #if os(iOS)
        view.accessory = _bar(editor) { [weak view] in _ = view?.claim($0) }
        #endif
        ring = (view, widget)
        host.host(view, over: widget.rect, page: index)
        view.takeFocus()
        view.scrollToVisible(view.bounds)
        scripts?.focus(widget, editor: editor)
    }

    private func _pick(_ widget: Annot, field: Field, editor: DocumentEditor) {
        end(editor: editor)
        guard let host = editor.host, let index = widget.page?.index else { return }
        let font = FieldAppearance.declaredFont(for: widget)
        let picker = ListPicker(options: field.options.map(\.display), row: field.selection.first ?? 0, height: font.pointSize + 2)
        picker.onChange = { [weak self, weak editor] row in
            guard let self, let editor else { return }
            set(field, selection: [row], editor: editor)
        }
        picker.onCommand = _commands(widget, editor: editor)
        #if os(iOS)
        picker.accessory = _bar(editor) { [weak picker] in _ = picker?.claim($0) }
        #endif
        let box = ScaledBox(content: picker, base: widget.rect.size, font: font)
        ring = (box, widget)
        host.host(box, over: widget.rect, page: index)
        picker.responder.takeFocus()
    }

    private func _commands(_ widget: Annot, editor: DocumentEditor) -> (KeyCommand) -> Bool {
        { [weak self, weak editor] key in
            guard let self, let editor else { return false }
            return _command(key, widget: widget, editor: editor)
        }
    }

    private func _command(_ key: KeyCommand, widget: Annot, editor: DocumentEditor) -> Bool {
        switch key {
        case .tab:
            move(1, from: widget, editor: editor)
        case .backtab:
            move(-1, from: widget, editor: editor)
        case .cancel:
            end(editor: editor)
        case .newline where widget.field.kind == .list:
            end(editor: editor)
        case .newline, .press:
            activate(widget, editor: editor)
        case .move(.left, extend: false), .move(.up, extend: false):
            return _cycle(-1, from: widget, editor: editor)
        case .move(.right, extend: false), .move(.down, extend: false):
            return _cycle(1, from: widget, editor: editor)
        default:
            return false
        }
        return true
    }

    #if os(iOS)
    private func _bar(_ editor: DocumentEditor, send: @escaping (KeyCommand) -> Void) -> UIView {
        UIToolbar.fields(send: send) { [weak self, weak editor] in
            guard let self, let editor else { return }
            end(editor: editor)
        }
    }
    #endif

    private func _cycle(_ delta: Int, from widget: Annot, editor: DocumentEditor) -> Bool {
        let field = widget.field
        guard field.kind == .radio else { return false }
        let group = Self.tabOrder(in: doc).filter(field.widgets.contains)
        guard let index = group.firstIndex(of: widget) else { return false }
        let next = group[(index + delta + group.count) % group.count]
        _focus(next, editor: editor)
        set(field, states: field.toggled(next), editor: editor)
        return true
    }

    private func _signatureMenu(_ widget: Annot, editor: DocumentEditor) {
        guard let check = signing.check(for: widget) else {
            return SignatureList.present(into: widget, editor: editor)
        }
        guard let view = ring?.view, view.window != nil else { return }
        let lines = DigitalSigning.lines(for: check)
        #if os(macOS)
        let menu = NSMenu()
        lines.forEach { menu.addItem(withTitle: $0, action: nil, keyEquivalent: "") }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: view.isFlipped ? view.bounds.maxY : 0), in: view)
        #else
        Popover.show { _ in
            VStack(alignment: .leading, spacing: 4) {
                ForEach(lines, id: \.self) { Text($0) }
            }
            .padding()
        }
        #endif
    }

    private func _push(_ widget: Annot, editor: DocumentEditor) {
        let action = doc.store.dict(widget.dict["A"])
        if doc.store.resolve(action["S"]).name == "ResetForm" {
            reset(editor: editor, action: action)
        } else {
            editor.follow(widget)
        }
    }
}
