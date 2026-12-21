import SwiftUI
import UniformTypeIdentifiers

struct FieldProperties: View {
    @ObservedObject var editor: DocumentEditor
    let widget: Annot
    let redraw: () -> Void
    @State private var problem: (key: String, text: String)?
    @State private var pending: FieldAction?

    private static let sizes: ClosedRange<CGFloat> = 2 ... 200
    private static let lengths = 1 ... Int(Int32.max)

    private static var _runs: some View {
        Text("Only Reset Form runs in this app. Submit Form and Import Data run in other PDF apps.").foregroundStyle(.secondary)
    }

    var body: some View {
        let field = widget.field
        let kind = field.kind
        Group {
            Section {
                if widget.isFrozen { Text("This field is locked.").foregroundStyle(.secondary) }
                _text("Name", key: "T", value: field.named.partialName ?? "") { FieldAuthoring.rename(field, to: $0) }
                if field.named.parent != nil { LabeledContent("Full Name", value: field.name) }
                _text("Tooltip", key: "TU", value: field.named.alternateName ?? "") { text in
                    field.named.alternateName = text.isEmpty ? nil : text
                    return nil
                }
                _flag("Read Only", .readOnly, field)
                if kind != .push { _flag("Required", .required, field) }
                _flag("No Export", .noExport, field)
            } header: {
                Text(FormsTool.allCases.first { $0.kind == kind }?.title ?? "")
            }
            switch kind {
            case .text?: _textOptions(field)
            case .checkbox?, .radio?: _exportValue
            case .combo?, .list?: _choices(field)
            case .push?: _button
            default: EmptyView()
            }
            _appearance(field)
        }
        .disabled(widget.isFrozen)
    }

    private var _session: FormsSession {
        editor.session(FormsSession.self)
    }

    @discardableResult
    private func _change(_ key: String?, _ edit: @escaping @MainActor () -> String?) -> Bool {
        var ran = false
        _session.change(widget, {
            let refusal = edit()
            problem = refusal.flatMap { text in key.map { ($0, text) } }
            ran = refusal == nil
        }, done: { applied in
            if !applied { redraw() }
        })
        return ran
    }

    private func _apply(_ edit: @escaping @MainActor () -> Void) {
        _change(nil) {
            edit()
            return nil
        }
    }

    @ViewBuilder
    private func _text(
        _ title: LocalizedStringKey,
        key: String,
        value: @autoclosure @escaping () -> String,
        prompt: Text = Text("-"),
        _ apply: @escaping @MainActor (String) -> String?
    ) -> some View {
        CommitField(title, key: "Field." + key, value: value(), prompt: prompt, editor: editor) { draft in
            _change(key) { apply(draft) }
        }
        if let problem, problem.key == key { Text(problem.text).foregroundStyle(.red) }
    }

    private func _flag(_ title: LocalizedStringKey, _ flag: Field.Flags, _ field: Field) -> some View {
        Toggle(title, isOn: Binding(get: { field.flags.contains(flag) }, set: { on in
            _apply {
                FieldAuthoring.set(flag, on, of: field)
                if field.kind == .text { editor.formFiller.protect(field) }
            }
        }))
    }

    private func _textOptions(_ field: Field) -> some View {
        Section("Text") {
            _flag("Multiline", .multiline, field)
            _flag("Password", .password, field)
            let length = field.maxLength ?? 0
            Toggle("Limit Length", isOn: Binding(get: { length > 0 }, set: { on in
                _limit(field, on ? max((editor.formFiller.shown(field) ?? field.string).count, Self.lengths.lowerBound) : nil)
            }))
            if length > 0 {
                NumberField("Max Length", value: Binding(get: { length }, set: { _limit(field, $0) }), in: Self.lengths)
            }
            _flag("Comb", .comb, field)
                .disabled(length == 0)
                .help(String(localized: "Comb needs a maximum length."))
        }
    }

    private func _limit(_ field: Field, _ length: Int?) {
        guard length != field.maxLength else { return }
        _apply {
            FieldAuthoring.setMaxLength(field, length)
            editor.formFiller.protect(field)
        }
    }

    private var _exportValue: some View {
        Section("Button") {
            _text("Export Value", key: "Export", value: FieldAuthoring.export(of: widget)) { FieldAuthoring.setExport(widget, to: $0) }
        }
    }
}

extension FieldProperties {
    private func _choices(_ field: Field) -> some View {
        Section("Choices") {
            if field.kind == .combo { _flag("Editable", .edit, field) }
            if field.kind == .list { _flag("Multiple Selection", .multiSelect, field) }
            ForEach(Array(field.options.enumerated()), id: \.offset) { index, option in
                HStack {
                    _text("Display", key: "Opt.\(index).display", value: _option(field, index)?.display ?? "") { text in
                        FieldAuthoring.setOption(field, at: index, display: text)
                        return nil
                    }
                    Button { _apply { FieldAuthoring.removeOption(field, at: index) } } label: {
                        Label("Remove Choice", systemImage: "minus.circle")
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                }
                _text(
                    "Export Value",
                    key: "Opt.\(index).export",
                    value: _option(field, index).map { $0.export == $0.display ? "" : $0.export } ?? "",
                    prompt: Text(option.display)
                ) { text in
                    FieldAuthoring.setOption(field, at: index, export: text)
                    return nil
                }
            }
            CommitField("Add Choice", key: "Field.Opt.new", value: "", prompt: Text("New Choice"), editor: editor) { text in
                _apply { FieldAuthoring.addOption(field, text) }
                return false
            }
        }
    }

    private func _option(_ field: Field, _ index: Int) -> (export: String, display: String)? {
        field.options.dropFirst(index).first
    }

    private var _button: some View {
        let action = _action
        return Section("Button") {
            _text("Caption", key: "CA", value: widget.store.lookup(widget.dict["MK"], "CA").text ?? "") { text in
                widget.edit("MK") { $0["CA"] = text.isEmpty ? nil : .text(text) }
                return nil
            }
            MenuPicker("Action", selection: Binding(get: { action.kind }, set: { _pick($0, over: action) })) {
                ForEach(FieldAction.Kind.allCases, id: \.self) { Text($0.title).tag(FieldAction.Kind?.some($0)) }
                if case let .other(names) = action { Text("Other: \(names)").tag(FieldAction.Kind?.none) }
            }
            switch action.kind {
            case .submit?: _submitOptions
            case .importData?: _importOptions
            default: EmptyView()
            }
        }
    }

    private var _action: FieldAction {
        let stored = FieldAuthoring.action(of: widget)
        guard let pending, pending.kind != stored.kind else { return stored }
        return pending
    }

    private var _submission: Submission? {
        guard case let .submit(submission) = _action else { return nil }
        return submission
    }

    private func _pick(_ kind: FieldAction.Kind?, over shown: FieldAction) {
        guard let kind, kind != shown.kind else { return }
        pending = nil
        guard kind != FieldAuthoring.action(of: widget).kind else { return }
        switch kind {
        case .nothing: _set(.nothing)
        case .reset: _set(.reset)
        case .submit: _set(.submit(Submission()))
        case .importData: _set(.importData(""))
        }
    }

    private func _set(_ action: FieldAction) {
        guard action.target?.isEmpty != true else { return pending = action }
        pending = nil
        _change("URL") { FieldAuthoring.setAction(widget, action) }
    }

    private func _submitting<T>(_ path: WritableKeyPath<Submission, T>, _ fallback: T) -> Binding<T> {
        Binding(get: { _submission?[keyPath: path] ?? fallback }, set: { value in
            guard var next = _submission else { return }
            next[keyPath: path] = value
            _set(.submit(next))
        })
    }

    @ViewBuilder
    private var _submitOptions: some View {
        _text("URL", key: "URL", value: _action.target ?? "") { text in
            guard var next = _submission else { return nil }
            next.url = text
            return FieldAuthoring.setAction(widget, .submit(next))
        }
        MenuPicker("Format", selection: _submitting(\.format, .fdf)) {
            ForEach(Submission.Format.allCases, id: \.self) { Text(verbatim: $0.title).tag($0) }
        }
        if _submission?.format != .pdf { Toggle("Include Empty Fields", isOn: _submitting(\.includesEmpty, false)) }
        if _submission?.format == .html { Toggle("Use GET", isOn: _submitting(\.usesGet, false)) }
        Self._runs
    }

    @ViewBuilder
    private var _importOptions: some View {
        _text("File", key: "File", value: _action.target ?? "") { FieldAuthoring.setAction(widget, .importData($0)) }
        Button("Choose…") {
            Task {
                let types = ["fdf", "xfdf"].compactMap { UTType(filenameExtension: $0) }
                guard let url = await FilePicker.urls(types.isEmpty ? [.data] : types, on: editor.presenter).first else { return }
                _set(.importData(FieldAuthoring.path(of: url, from: editor.model?.fileURL)))
            }
        }
        Self._runs
    }

    private func _appearance(_ field: Field) -> some View {
        let store = widget.store
        let mk = store.dict(widget.dict["MK"])
        let size = widget.look.size
        let style = FieldBorder(rawValue: store.resolve(store.dict(widget.dict["BS"])["S"]).name ?? "S") ?? .solid
        return Section("Appearance") {
            if [.text, .combo, .list].contains(field.kind) {
                AlignmentPicker(selection: Binding(get: { FreeTextLayout.quadding[FieldAppearance.quadding(of: widget)] }, set: { align in
                    _apply { FieldAuthoring.setAlignment(field, FreeTextLayout.quadding.firstIndex(of: align) ?? 0) }
                }), options: FreeTextLayout.quadding)
            }
            if field.kind != .signature {
                Toggle("Auto Font Size", isOn: Binding(get: { size <= 0 }, set: { auto in _resize(auto ? 0 : _shownSize(field)) }))
                if size > 0 {
                    NumberField("Font Size", value: Binding(get: { size }, set: _resize), in: Self.sizes, digits: 2, unit: String(localized: "pt"))
                }
            }
            ForEach([("BC", "Border Color"), ("BG", "Fill Color")] as [(String, LocalizedStringKey)], id: \.0) { key, title in
                LabeledContent(title) {
                    ColorWell(color: Binding(
                        get: { RGBA(pdf: store.resolve(mk[key]).numbers ?? []) ?? .clear },
                        set: { color in _apply { widget.edit("MK") { $0[key] = color.pdf } } }
                    ))
                }
            }
            MenuPicker("Border Style", selection: Binding(get: { style }, set: { next in
                _apply {
                    let width = widget.borderWidth
                    widget.border { entries in
                        if entries["W"] == nil { entries["W"] = .real(width) }
                        entries["S"] = .name(next.rawValue)
                        if next != .dashed { entries["D"] = nil }
                    }
                }
            })) {
                ForEach(FieldBorder.allCases, id: \.self) { Text($0.title).tag($0) }
            }
        }
    }

    private func _resize(_ size: CGFloat) {
        guard size != widget.look.size else { return }
        _apply { widget.restyle { $0.size = size } }
    }

    private func _shownSize(_ field: Field) -> CGFloat {
        let shown = FieldAppearance.fontSize(of: widget, text: editor.formFiller.shown(field)).rounded()
        return min(max(shown, Self.sizes.lowerBound), Self.sizes.upperBound)
    }
}
