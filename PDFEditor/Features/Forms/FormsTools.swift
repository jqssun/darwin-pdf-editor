import SwiftUI

enum FormsTool: CaseIterable, Identifiable {
    case fill, push, checkbox, radio, text, list, combo, signature

    var id: Self {
        self
    }

    var kind: FieldKind? {
        switch self {
        case .fill: nil
        case .push: .push
        case .checkbox: .checkbox
        case .radio: .radio
        case .text: .text
        case .list: .list
        case .combo: .combo
        case .signature: .signature
        }
    }

    var title: String {
        switch self {
        case .fill: String(localized: "Fill")
        case .push: String(localized: "Push Button")
        case .checkbox: String(localized: "Check Box")
        case .radio: String(localized: "Radio Button")
        case .text: String(localized: "Text Field")
        case .list: String(localized: "List Box")
        case .combo: String(localized: "Combo Box")
        case .signature: String(localized: "Signature Field")
        }
    }

    var symbol: String {
        switch self {
        case .fill: "hand.point.up.left"
        case .push: "capsule.inset.filled"
        case .checkbox: "checkmark.square"
        case .radio: "circle.inset.filled"
        case .text: "character.textbox"
        case .list: "list.bullet"
        case .combo: "chevron.up.chevron.down"
        case .signature: "signature"
        }
    }

    var help: String {
        switch self {
        case .fill: String(localized: "Fill in form fields")
        case .push: String(localized: "Add a push button")
        case .checkbox: String(localized: "Add a check box")
        case .radio: String(localized: "Add a radio button")
        case .text: String(localized: "Add a text field")
        case .list: String(localized: "Add a list box")
        case .combo: String(localized: "Add a combo box")
        case .signature: String(localized: "Add a signature field")
        }
    }

    var hint: String {
        switch self {
        case .fill: Platform.tip(
                click: String(localized: "Click a field to fill it in. Press Tab to go to the next field."),
                tap: String(localized: "Tap a field to fill it in. Press Tab to go to the next field.")
            )
        case .push: String(localized: "Drag to draw a button. Choose its action in the field properties.")
        case .checkbox: Platform.tip(
                click: String(localized: "Click to place a check box or drag to size it."),
                tap: String(localized: "Tap to place a check box or drag to size it.")
            )
        case .radio: Platform.tip(
                click: String(localized: "Click to place a radio button. Select a button first to add to its group."),
                tap: String(localized: "Tap to place a radio button. Select a button first to add to its group.")
            )
        case .text: Platform.tip(
                click: String(localized: "Drag to draw a text field or click to place one."),
                tap: String(localized: "Drag to draw a text field or tap to place one.")
            )
        case .list: String(localized: "Drag to draw a list box. Add its choices in the field properties.")
        case .combo: String(localized: "Drag to draw a combo box. Add its choices in the field properties.")
        case .signature: String(localized: "Drag to draw a signature field. Sign it with \(FormsTool.fill.title).")
        }
    }
}

@MainActor
final class FormsSession: ObservableObject, EditorSession {
    static let mode = EditorMode.forms
    unowned let editor: DocumentEditor
    let fill = FillTool()
    private let fields: [FieldKind: FieldTool]
    private var confirmed = false

    init(editor: DocumentEditor) {
        self.editor = editor
        fields = Dictionary(uniqueKeysWithValues: FormsTool.allCases.compactMap(\.kind).map { ($0, FieldTool($0)) })
    }

    func page(_ tool: FormsTool) -> PageTool? {
        guard let kind = tool.kind else { return fill }
        return fields[kind]
    }

    func select(_ tool: FormsTool) {
        if tool == .radio { fields[.radio]?.group = Self.group(of: editor.pointer.selected) }
        if let page = page(tool) { editor.use(page, in: Self.mode) }
    }

    static func group(of widget: Annot?) -> Field? {
        guard let widget, widget.isWidget else { return nil }
        let field = widget.field
        return field.kind == .radio && field.num != widget.num ? field : nil
    }

    var group: Field? {
        fields[.radio]?.group
    }

    static var clearTitle: String {
        String(localized: "Clear Form…")
    }

    var canClear: Bool {
        !editor.doc.fields.isEmpty
    }

    func clear() {
        Task {
            guard await Confirm.ask(
                String(localized: "All form fields will be reset."),
                action: String(localized: "Reset"),
                on: editor.presenter
            ) else { return }
            editor.formFiller.reset(editor: editor)
        }
    }

    func permits(then retry: (@MainActor () -> Void)? = nil, otherwise cancel: (@MainActor () -> Void)? = nil) -> Bool {
        let doc = editor.doc
        switch FieldAuthoring.lock(of: doc) {
        case .xfa?:
            Platform.beep()
            cancel?()
            return false
        case .signed? where !confirmed: break
        default: return true
        }
        Task {
            guard await DigitalSigning.confirmChange(doc, on: editor.presenter) else {
                cancel?()
                return
            }
            confirmed = true
            retry?()
        }
        return false
    }

    func change(
        _ widget: Annot,
        name: String = FieldAuthoring.changeName,
        _ edit: @escaping @MainActor () -> Void,
        done: @escaping @MainActor (Bool) -> Void = { _ in }
    ) {
        guard !widget.isFrozen else {
            Platform.beep()
            return done(false)
        }
        guard permits(then: { [weak self] in self?.change(widget, name: name, edit, done: done) }, otherwise: { done(false) }) else { return }
        editor.perform(name, edit)
        done(true)
    }
}

@MainActor
enum FormsPane {
    case tool(FormsTool)
    case field(Annot)
    case pointer
    case fields

    init?(_ editor: DocumentEditor) {
        if let tool = editor.session(FormsSession.self).tool {
            self = .tool(tool)
        } else if editor.tool === editor.pointer {
            let selection = editor.pointer.selection
            if selection.count > 1 {
                self = .fields
            } else if let widget = selection.first, widget.page != nil {
                self = .field(widget)
            } else {
                self = .pointer
            }
        } else {
            return nil
        }
    }

    var title: String? {
        switch self {
        case let .tool(tool): tool.title
        case let .field(widget): widget.field.kind.flatMap { kind in FormsTool.allCases.first { $0.kind == kind } }?.title
        case .pointer, .fields: nil
        }
    }
}
