import SwiftUI

#if os(iOS)
struct LabeledContent<Label: View, Content: View>: View {
    private let label: Label
    private let content: Content

    init(@ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) {
        self.content = content()
        self.label = label()
    }

    var body: some View {
        if #available(iOS 16, *) {
            SwiftUI.LabeledContent { content } label: { label }
        } else {
            HStack {
                label
                Spacer()
                _value
                    .multilineTextAlignment(.trailing)
            }
        }
    }

    @ViewBuilder private var _value: some View {
        if Content.self == Text.self {
            content.foregroundColor(.secondary)
        } else {
            content
        }
    }
}

extension LabeledContent where Label == Text {
    init(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        self.init(content: content) { Text(title) }
    }
}

extension LabeledContent where Label == Text, Content == Text {
    init(_ title: LocalizedStringKey, value: some StringProtocol) {
        self.init(title) { Text(value) }
    }

    init<F: FormatStyle>(_ title: LocalizedStringKey, value: F.FormatInput, format: F) where F.FormatInput: Equatable, F.FormatOutput == String {
        self.init(title) { Text(value, format: format) }
    }
}

enum GroupedForm {
    case grouped
}

extension View {
    func formStyle(_: GroupedForm) -> some View {
        self
    }
}

extension ShapeStyle where Self == Color {
    static var separatorEdge: Color {
        .separator
    }
}
#else
extension ShapeStyle where Self == SeparatorShapeStyle {
    static var separatorEdge: SeparatorShapeStyle {
        .separator
    }
}
#endif

struct MenuPicker<Value: Hashable, Label: View, Content: View>: View {
    @Binding private var selection: Value
    private let hidesLabel: Bool
    private let content: Content
    private let label: Label

    init(selection: Binding<Value>, hidesLabel: Bool = false, @ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) {
        _selection = selection
        self.hidesLabel = hidesLabel
        self.content = content()
        self.label = label()
    }

    var body: some View {
        if hidesLabel {
            _menu.labelsHidden()
        } else {
            #if os(macOS)
            _picker
            #else
            if #available(iOS 16, *) {
                _menu
            } else {
                LabeledContent { _menu.labelsHidden() } label: { label }
            }
            #endif
        }
    }

    private var _picker: some View {
        Picker(selection: $selection) { content } label: { label }
    }

    @ViewBuilder private var _menu: some View {
        #if os(macOS)
        _picker
        #else
        _picker.pickerStyle(.menu)
        #endif
    }
}

extension MenuPicker where Label == Text {
    init(_ title: LocalizedStringKey, selection: Binding<Value>, hidesLabel: Bool = false, @ViewBuilder content: () -> Content) {
        self.init(selection: selection, hidesLabel: hidesLabel, content: content) { Text(title) }
    }
}

struct SegmentedPicker<Value: Hashable, Content: View>: View {
    private let title: LocalizedStringKey
    @Binding private var selection: Value
    private let content: Content

    init(_ title: LocalizedStringKey, selection: Binding<Value>, @ViewBuilder content: () -> Content) {
        self.title = title
        _selection = selection
        self.content = content()
    }

    var body: some View {
        Picker(title, selection: $selection) { content }
            .pickerStyle(.segmented)
            ._formLabel(title)
    }
}

struct FormTextField: View {
    private let title: LocalizedStringKey
    private let field: TextField<Text>

    init(_ title: LocalizedStringKey, text: Binding<String>, prompt: Text? = nil, axis: Axis = .horizontal) {
        self.title = title
        if #available(iOS 16, *) {
            field = TextField(title, text: text, prompt: prompt, axis: axis)
        } else {
            field = prompt.map { TextField(title, text: text, prompt: $0) } ?? TextField(title, text: text)
        }
    }

    init<F: ParseableFormatStyle>(_ title: LocalizedStringKey, value: Binding<F.FormatInput>, format: F) where F.FormatOutput == String {
        self.title = title
        field = TextField(title, value: value, format: format)
    }

    init<F: ParseableFormatStyle>(_ title: LocalizedStringKey, value: Binding<F.FormatInput?>, format: F) where F.FormatOutput == String {
        self.title = title
        field = TextField(title, value: value, format: format)
    }

    var body: some View {
        field._formLabel(title)
    }
}

struct NumberField<Value: Strideable>: View {
    private let title: LocalizedStringKey
    private let value: Binding<Value>
    private let range: ClosedRange<Value>
    private let step: Value.Stride
    private let formatter = NumberFormatter()
    @State private var draft: String?
    @FocusState private var focused: Bool

    init(
        _ title: LocalizedStringKey,
        value: Binding<Value>,
        in range: ClosedRange<Value>,
        step: Value.Stride = 1,
        digits: Int = 0,
        unit: String? = nil,
        grouping: Bool = true
    ) {
        self.title = title
        self.value = value
        self.range = range
        self.step = step
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = digits
        formatter.usesGroupingSeparator = grouping
        formatter.isLenient = true
        if let unit { formatter.positiveSuffix = " " + unit }
    }

    var body: some View {
        LabeledContent(title) {
            HStack {
                TextField(title, text: Binding { draft ?? _text } set: { draft = $0 })
                    .labelsHidden()
                    #if os(iOS)
                    .keyboardType(.numbersAndPunctuation)
                    #endif
                    .focused($focused)
                    .onSubmit(_commit)
                    .onChange(of: focused) { if !$0 { _commit() } }
                    .onDisappear(perform: _commit)
                Stepper(title, value: Binding { value.wrappedValue } set: { _set($0) }, in: range, step: step)
                    .labelsHidden()
            }
        }
    }

    private var _text: String {
        formatter.string(for: value.wrappedValue) ?? ""
    }

    private func _commit() {
        defer { draft = nil }
        guard let draft, draft != _text, let next = formatter.number(from: draft) as? Value else { return }
        _set(next)
    }

    private func _set(_ next: Value) {
        draft = nil
        let clamped = min(max(next, range.lowerBound), range.upperBound)
        if clamped != value.wrappedValue { value.wrappedValue = clamped }
    }
}

extension View {
    func sheetWidth(_ width: CGFloat) -> some View {
        #if os(macOS)
        frame(width: width)
        #else
        frame(maxWidth: width)
        #endif
    }

    @ViewBuilder
    func tapSelects(_ select: @escaping () -> Void) -> some View {
        #if os(iOS)
        modifier(_TapSelect(select: select))
        #else
        self
        #endif
    }
}

private extension View {
    @ViewBuilder
    func _formLabel(_ title: LocalizedStringKey) -> some View {
        #if os(iOS)
        LabeledContent(title) { multilineTextAlignment(.trailing) }
        #else
        self
        #endif
    }
}

#if os(iOS)
private struct _TapSelect: ViewModifier {
    let select: () -> Void
    @Environment(\.editMode) private var mode

    func body(content: Content) -> some View {
        if #available(iOS 16, *) {
            content
        } else if mode?.wrappedValue.isEditing == true {
            content
        } else {
            content.contentShape(Rectangle()).onTapGesture(perform: select)
        }
    }
}
#endif
