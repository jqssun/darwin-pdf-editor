import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

@MainActor
final class FormFiller {
    static var fillName: String {
        String(localized: "Fill Form")
    }

    let doc: Doc
    private(set) var scripts: FormScripts?
    private var known: FormActions
    let signing: DigitalSigning
    let notice: XFAForm.Notice?
    private var editing: (inline: InlineEditor, widget: Annot)?
    private var ring: (view: PlatformView, widget: Annot)?
    private var pressed: (widget: Annot, inside: Bool)?
    private var secrets: [Field: String] = [:]
    #if os(iOS)
    var bar: UIView?
    #endif

    init(doc: Doc) {
        self.doc = doc
        doc.store.begin()
        let scripts = FormScripts(doc: doc)
        self.scripts = scripts
        known = scripts?.actions ?? FormActions(doc: doc)
        notice = XFAForm.open(doc)
        FieldAppearance.prepare(doc) { scripts?.display($0) }
        _ = doc.store.end()
        doc.preparers.append { FieldAppearance.flag($0) }
        signing = DigitalSigning(doc: doc)
    }

    var focused: Annot? {
        editing?.widget ?? ring?.widget
    }

    func reloadScripts() {
        let fresh = FormActions(doc: doc)
        guard fresh != known else { return }
        known = fresh
        if let scripts { scripts.actions = fresh } else { scripts = FormScripts(doc: doc, opening: false) }
    }

    func shown(_ field: Field) -> String? {
        _secret(field) ?? scripts?.display(field)
    }

    func protect(_ field: Field) {
        if field.isSecret {
            let text = field.normalized(_secret(field) ?? field.string)
            secrets[field] = text
            field.fill(text)
        } else if let text = secrets.removeValue(forKey: field) {
            field.fill(text)
        }
    }

    private func _secret(_ field: Field) -> String? {
        field.isSecret ? secrets[field] : nil
    }

    var isPressing: Bool {
        pressed != nil
    }

    static func widget(at point: CGPoint, on page: Page) -> Annot? {
        page.annots.last { $0.isActive && $0.rect.contains(point) }
    }

    func click(_ widget: Annot, editor: DocumentEditor) {
        scripts?.mouseDown(widget, editor: editor)
        activate(widget, editor: editor)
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
            Task { await _signatureMenu(widget, editor: editor) }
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
        pressed = (widget, true)
    }

    func track(_ hit: PageHit) {
        guard let widget = pressed?.widget else { return }
        pressed?.inside = widget.page == hit.page && widget.rect.contains(hit.point)
    }

    func release(editor: DocumentEditor) {
        guard let (widget, inside) = pressed else { return }
        pressed = nil
        if inside { activate(widget, editor: editor) }
    }

    func explain(_ widget: Annot, editor: DocumentEditor) {
        guard let view = editor.host as? PlatformView, let index = widget.page?.index,
              let rect = editor.host?.viewRect(widget.rect, page: index) else { return }
        let field = widget.field
        guard field.kind == .signature, field.value?.dict != nil else {
            let tip = String(localized: "Use \(EditorMode.forms.title) > \(FormsTool.fill.title) to fill in fields.")
            return Popover.show(from: view, rect: rect) { _ in Text(tip).padding() }
        }
        Task { await _showStatus(widget, from: view, rect: rect) }
    }

    func end(editor: DocumentEditor) {
        pressed = nil
        _end(editor, refocus: true)
    }

    func set(_ field: Field, to value: String, editor: DocumentEditor) {
        if field.isButton {
            return set(field, states: field.states(for: value), editor: editor)
        }
        let new = field.normalized(value)
        if field.isSecret {
            secrets[field] = new
            return editor.perform(Self.fillName) {
                field.fill(new)
                FieldAppearance.refresh(field, text: new)
            }
        }
        if let scripts { return scripts.commit(field, value: new, editor: editor) }
        editor.perform(Self.fillName) { field.fill(new) }
    }

    func set(_ field: Field, states new: [Bool], editor: DocumentEditor) {
        if let scripts { return scripts.check(field, states: new, editor: editor) }
        editor.perform(Self.fillName) { field.set(states: new) }
    }

    func set(_ field: Field, selection new: [Int], editor: DocumentEditor) {
        editor.perform(Self.fillName) { field.select(new) }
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
        editor.perform(FormsSession.clearTitle) {
            for field in fields {
                guard field.kind == .signature else {
                    field.reset()
                    if secrets.removeValue(forKey: field) != nil { FieldAppearance.refresh(field) }
                    continue
                }
                let placed = field.widgets.flatMap { SignaturePlacement.signatures(in: $0) }
                guard !placed.isEmpty else { continue }
                editor.remove(placed, name: FormsSession.clearTitle)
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

    private func _end(_ editor: DocumentEditor, refocus: Bool) {
        if editing != nil {
            _finish(.commit, refocus: refocus, editor: editor)
        }
        if let ring {
            self.ring = nil
            editor.host?.unhost(ring.view, refocus: refocus)
            scripts?.blur(ring.widget, editor: editor)
        }
    }

    private func _finish(_ end: InlineEditor.End, refocus: Bool, editor: DocumentEditor) {
        guard case let (inline, widget)? = editing else { return }
        editing = nil
        let field = widget.field
        let text = inline.text
        inline.close(refocus: refocus)
        if field.kind == .text, end != .cancel {
            set(field, to: text, editor: editor)
        }
        scripts?.blur(widget, editor: editor)
        switch end {
        case .next: move(1, from: widget, editor: editor)
        case .previous: move(-1, from: widget, editor: editor)
        case .commit, .cancel: break
        }
    }

    private func _track(_ inline: InlineEditor, widget: Annot, editor: DocumentEditor) {
        inline.onEnd = { [weak self, weak editor, unowned inline] end in
            guard let self, let editor, editing?.inline === inline else { return }
            _finish(end, refocus: end == .commit || end == .cancel, editor: editor)
        }
        _attach(inline, editor: editor)
        editing = (inline, widget)
    }

    private func _edit(_ widget: Annot, field: Field, editor: DocumentEditor) {
        guard let host = editor.host, let index = widget.page?.index else { return end(editor: editor) }
        _end(editor, refocus: false)
        scripts?.focus(widget, editor: editor)
        let flags = field.flags
        let style: InlineEditor.Style = flags.contains(.password) ? .secure : flags.contains(.multiline) ? .multiline : .line
        let text = _secret(field) ?? field.string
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
        _track(inline, widget: widget, editor: editor)
        inline.show(in: host)
    }

    private func _combo(_ widget: Annot, field: Field, editor: DocumentEditor) {
        let options = field.options
        guard let host = editor.host, let index = widget.page?.index, !options.isEmpty || !field.string.isEmpty else {
            return end(editor: editor)
        }
        _end(editor, refocus: false)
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
        _track(inline, widget: widget, editor: editor)
        inline.show(in: host)
    }

    private func _focus(_ widget: Annot, editor: DocumentEditor) {
        guard let host = editor.host, let index = widget.page?.index else { return end(editor: editor) }
        _end(editor, refocus: false)
        let view = FocusRing()
        view.onCommand = _commands(widget, editor: editor)
        _attach(view, editor: editor)
        ring = (view, widget)
        host.host(view, over: widget.rect, page: index)
        view.takeFocus()
        view.scrollToVisible(view.bounds)
        scripts?.focus(widget, editor: editor)
    }

    private func _pick(_ widget: Annot, field: Field, editor: DocumentEditor) {
        guard let host = editor.host, let index = widget.page?.index else { return end(editor: editor) }
        _end(editor, refocus: false)
        let font = FieldAppearance.declaredFont(for: widget)
        let picker = ListPicker(options: field.options.map(\.display), row: field.selection.first ?? 0, height: font.pointSize + 2)
        picker.onChange = { [weak self, weak editor] row in
            guard let self, let editor else { return }
            set(field, selection: [row], editor: editor)
        }
        picker.onCommand = _commands(widget, editor: editor)
        _attach(picker, editor: editor)
        let box = ScaledBox(content: picker, font: font)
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

    private func _signatureMenu(_ widget: Annot, editor: DocumentEditor) async {
        guard let view = ring?.view, ring?.widget == widget else { return }
        guard await !_showStatus(widget, from: view, rect: view.bounds), ring?.widget == widget, view.window != nil else { return }
        SignatureList.present(into: widget, editor: editor, from: view)
    }

    @discardableResult
    private func _showStatus(_ widget: Annot, from view: PlatformView, rect: CGRect) async -> Bool {
        guard let check = await signing.check(for: widget), view.window != nil else { return false }
        await _showCheck(DigitalSigning.lines(for: check), from: view, rect: rect)
        return true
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
