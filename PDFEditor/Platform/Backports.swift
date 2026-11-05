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
                content
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.trailing)
            }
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

struct Grid<Content: View>: View {
    private let alignment: Alignment
    private let content: Content

    init(alignment: Alignment, @ViewBuilder content: () -> Content) {
        self.alignment = alignment
        self.content = content()
    }

    var body: some View {
        if #available(iOS 16, *) {
            SwiftUI.Grid(alignment: alignment) { content }
        } else {
            VStack(alignment: alignment.horizontal) { content }
        }
    }
}

struct GridRow<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        if #available(iOS 16, *) {
            SwiftUI.GridRow { content }
        } else {
            HStack { content }
        }
    }
}

enum GroupedForm {
    case grouped
}

extension View {
    @ViewBuilder
    func formStyle(_ style: GroupedForm) -> some View {
        if #available(iOS 16, *) {
            formStyle(SwiftUI.GroupedFormStyle())
        } else {
            self
        }
    }
}
#endif

struct MenuPicker<Value: Hashable, Label: View, Content: View>: View {
    @Binding private var selection: Value
    private let content: Content
    private let label: Label

    init(selection: Binding<Value>, @ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) {
        _selection = selection
        self.content = content()
        self.label = label()
    }

    var body: some View {
        #if os(macOS)
        _picker
        #else
        if #available(iOS 16, *) {
            _picker.pickerStyle(.menu)
        } else {
            LabeledContent { _picker.pickerStyle(.menu).labelsHidden() } label: { label }
        }
        #endif
    }

    private var _picker: some View {
        Picker(selection: $selection) { content } label: { label }
    }
}

extension MenuPicker where Label == Text {
    init(_ title: LocalizedStringKey, selection: Binding<Value>, @ViewBuilder content: () -> Content) {
        self.init(selection: selection, content: content) { Text(title) }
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

    @ViewBuilder
    func formLabel(_ title: LocalizedStringKey) -> some View {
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
