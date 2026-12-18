import SwiftUI

enum EditorMode: CaseIterable, Identifiable {
    case annotations
    case contents
    case forms
    case measure

    var id: Self {
        self
    }

    var title: String {
        switch self {
        case .annotations: String(localized: "Annotations")
        case .contents: String(localized: "Contents")
        case .forms: String(localized: "Forms")
        case .measure: String(localized: "Measure")
        }
    }

    var symbol: String {
        switch self {
        case .annotations: "highlighter"
        case .contents: "pencil"
        case .forms: "list.bullet.rectangle"
        case .measure: "ruler"
        }
    }

    var help: String {
        switch self {
        case .annotations: String(localized: "Annotation tools")
        case .contents: String(localized: "Content tools")
        case .forms: String(localized: "Form tools")
        case .measure: String(localized: "Measure tools")
        }
    }
}

struct ModeToolbar: View {
    @ObservedObject var editor: DocumentEditor
    var sheet = false
    var compact = false
    var format: (@MainActor @Sendable () -> Void)?

    var body: some View {
        if sheet || editor.showsTools {
            ToolStrip {
                if compact, !sheet {
                    ToolButton(ToolbarEntry.selection.title, symbol: ToolbarEntry.selection.symbol, selected: editor.tool === editor.marquee) {
                        editor.toggleMarquee()
                    }
                    Divider()
                }
            } content: {
                if sheet { PageButtons(editor: editor) } else { ModeTools(editor: editor) }
            } trailing: {
                #if os(iOS)
                Divider()
                UndoButton(editor: editor)
                #endif
            }
            .environment(\.format, compact ? format.map { FormatAction(shown: editor.hasOptions, open: $0) } : nil)
            .modifier(_Icons(on: compact))
        }
    }
}

private struct _Icons: ViewModifier {
    let on: Bool

    func body(content: Content) -> some View {
        if on {
            content.labelStyle(.iconOnly)
        } else {
            content
        }
    }
}

struct ToolStrip<Leading: View, Content: View, Trailing: View>: View {
    private static var inset: EdgeInsets {
        EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12)
    }

    private let leading: Leading
    private let content: Content
    private let trailing: Trailing

    init(
        @ViewBuilder leading: () -> Leading,
        @ViewBuilder content: () -> Content,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.leading = leading()
        self.content = content()
        self.trailing = trailing()
    }

    var body: some View {
        _row
            .menuStyle(.borderlessButton)
            .frame(maxWidth: .infinity)
            .background(.bar)
    }

    #if os(macOS)
    private var _row: some View {
        _Flow(spacing: ToolButton.spacing, lineSpacing: 6, inset: Self.inset) {
            leading
            content
            trailing
        }
    }
    #else
    private var _row: some View {
        HStack(spacing: 0) {
            leading.padding(.leading, Self.inset.leading).padding(.vertical, Self.inset.top)
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: ToolButton.spacing) { content }
                        .padding(Self.inset)
                        .frame(maxHeight: .infinity)
                }
                .onPreferenceChange(_Selected.self) { id in
                    guard let id else { return }
                    withAnimation { proxy.scrollTo(id) }
                }
            }
            trailing.padding(.trailing, Self.inset.trailing).padding(.vertical, Self.inset.top)
        }
        .dynamicTypeSize(...DynamicTypeSize.large)
    }
    #endif
}

private struct UndoButton: View {
    let editor: DocumentEditor
    @State private var able = false

    var body: some View {
        Button { editor.activeUndo.undo() } label: {
            Label("Undo", systemImage: "arrow.uturn.backward")
        }
        .buttonStyle(.borderless)
        .disabled(!able)
        .onAppear(perform: _refresh)
        .onChange(of: ObjectIdentifier(editor.tool)) { _ in _refresh() }
        .onReceive(
            NotificationCenter.default.publisher(for: .NSUndoManagerCheckpoint)
                .merge(with: NotificationCenter.default.publisher(for: .NSUndoManagerDidUndoChange))
                .merge(with: NotificationCenter.default.publisher(for: .NSUndoManagerDidRedoChange))
        ) { _ in _refresh() }
    }

    private func _refresh() {
        able = editor.activeUndo.canUndo
    }
}

struct FormatAction {
    let shown: Bool
    let open: @MainActor @Sendable () -> Void
}

private struct _FormatKey: EnvironmentKey {
    static let defaultValue: FormatAction? = nil
}

private struct _Selected: PreferenceKey {
    static let defaultValue: String? = nil

    static func reduce(value: inout String?, nextValue: () -> String?) {
        value = value ?? nextValue()
    }
}

extension EnvironmentValues {
    var format: FormatAction? {
        get { self[_FormatKey.self] }
        set { self[_FormatKey.self] = newValue }
    }
}

#if os(macOS)
private struct _Flow: SwiftUI.Layout {
    let spacing: CGFloat
    let lineSpacing: CGFloat
    let inset: EdgeInsets

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let lines = _lines(proposal, subviews)
        guard !lines.isEmpty else { return .zero }
        return CGSize(
            width: (lines.map(\.width).max() ?? 0) + inset.leading + inset.trailing,
            height: lines.map(\.height).reduce(0, +) + lineSpacing * CGFloat(lines.count - 1) + inset.top + inset.bottom
        )
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        var y = bounds.minY + inset.top
        for line in _lines(proposal, subviews) {
            var x = bounds.minX + inset.leading
            for (index, size) in line.items {
                subviews[index].place(at: CGPoint(x: x, y: y + line.height / 2), anchor: .leading, proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += line.height + lineSpacing
        }
    }

    private struct Line {
        var items: [(Int, CGSize)] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func _lines(_ proposal: ProposedViewSize, _ subviews: Subviews) -> [Line] {
        let width = proposal.width.flatMap { $0 > 0 ? $0 : nil } ?? .infinity
        let limit = max(width - inset.leading - inset.trailing, 0)
        var lines: [Line] = []
        for (index, view) in subviews.enumerated() {
            var size = view.sizeThatFits(.unspecified)
            if size.width > limit { size = view.sizeThatFits(ProposedViewSize(width: limit, height: nil)) }
            if let last = lines.last, last.width + spacing + size.width <= limit {
                lines[lines.count - 1].items.append((index, size))
                lines[lines.count - 1].width += spacing + size.width
                lines[lines.count - 1].height = max(last.height, size.height)
            } else {
                lines.append(Line(items: [(index, size)], width: size.width, height: size.height))
            }
        }
        return lines
    }
}
#endif

private struct ModeTools: View {
    @ObservedObject var editor: DocumentEditor

    var body: some View {
        switch editor.mode {
        case .annotations: AnnotationsToolbar(editor: editor)
        case .contents: ContentsToolbar(editor: editor, session: editor.session(ContentsSession.self))
        case .forms: FormsToolbar(editor: editor, session: editor.session(FormsSession.self))
        case .measure: MeasureToolbar(editor: editor, session: editor.session(MeasureSession.self))
        }
    }
}

extension DocumentEditor {
    var hasOptions: Bool {
        guard showsTools else { return false }
        return switch mode {
        case .annotations: AnnotationsPane(self) != nil
        case .contents: session(ContentsSession.self).tool != nil
        case .forms: FormsPane(self) != nil
        case .measure: true
        }
    }

    var optionsTitle: String? {
        guard hasOptions else { return nil }
        return switch mode {
        case .annotations: AnnotationsPane(self)?.title
        case .contents: session(ContentsSession.self).tool?.title
        case .forms: FormsPane(self)?.title
        case .measure: session(MeasureSession.self).tool?.title ?? EditorMode.measure.title
        }
    }
}

struct ModeOptions: View {
    @ObservedObject var editor: DocumentEditor
    @State private var revision = 0

    var body: some View {
        Group {
            switch editor.mode {
            case .annotations: AnnotationsOptions(editor: editor, revision: revision)
            case .contents: Section { ContentsOptions(editor: editor, session: editor.session(ContentsSession.self)) }
            case .measure: Section { MeasureOptions(editor: editor, session: editor.session(MeasureSession.self)) }
            case .forms: FormsOptions(editor: editor)
            }
        }
        .onReceive(editor.pageChanged) { _ in revision &+= 1 }
    }
}

struct ToolButton: View {
    static var spacing: CGFloat {
        12
    }

    private let title: String
    private let symbol: String
    private let help: String?
    private let role: ButtonRole?
    private let selected: Bool?
    private let action: () -> Void

    init(_ title: some StringProtocol, symbol: String, help: String? = nil, role: ButtonRole? = nil, action: @escaping () -> Void) {
        self.title = String(title)
        self.symbol = symbol
        self.help = help
        self.role = role
        selected = nil
        self.action = action
    }

    init(_ title: some StringProtocol, symbol: String, help: String? = nil, selected: Bool, toggle: @escaping () -> Void) {
        self.title = String(title)
        self.symbol = symbol
        self.help = help
        role = nil
        self.selected = selected
        action = toggle
    }

    @Environment(\.format) private var format

    var body: some View {
        HStack(spacing: 4) {
            _control.help(help ?? title)
            if selected == true, let format, format.shown {
                Button(action: format.open) {
                    Label(String(localized: "\(title) Options"), systemImage: ToolbarEntry.format.symbol)
                }
                .labelStyle(.iconOnly)
            }
        }
        .buttonStyle(.borderless)
        .id(title)
        .preference(key: _Selected.self, value: selected == true ? title : nil)
    }

    @ViewBuilder private var _control: some View {
        if let selected {
            Toggle(isOn: Binding(get: { selected }, set: { on in
                action()
                if on { format?.open() }
            })) { _label }
                .toggleStyle(.button)
        } else {
            Button(role: role, action: action) { _label }
        }
    }

    private var _label: some View {
        Label(title, systemImage: symbol)
    }
}

struct ToolMenu: View {
    private let title: String
    private let symbol: String
    private let nodes: @MainActor () -> [MenuNode]

    init(_ title: String, symbol: String, nodes: @escaping @MainActor () -> [MenuNode]) {
        self.title = title
        self.symbol = symbol
        self.nodes = nodes
    }

    var body: some View {
        Menu {
            MenuNodes(nodes: nodes())
        } label: {
            Label(title, systemImage: symbol)
        }
        .fixedSize()
        .help(title)
    }
}

extension Array where Element: Equatable {
    func including(_ element: Element) -> Self {
        contains(element) ? self : self + [element]
    }
}
