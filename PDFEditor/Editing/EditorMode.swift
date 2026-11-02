import SwiftUI

enum EditorMode: CaseIterable, Identifiable {
    case annotate
    case edit
    case forms
    case scan
    case measure

    var id: Self {
        self
    }

    var title: LocalizedStringKey {
        switch self {
        case .annotate: "Annotate"
        case .edit: "Edit"
        case .forms: "Forms"
        case .scan: "Scan"
        case .measure: "Measure"
        }
    }

    var help: LocalizedStringKey {
        switch self {
        case .annotate: "Annotation tools"
        case .edit: "Edit tools"
        case .forms: "Form tools"
        case .scan: "Scan tools"
        case .measure: "Measure tools"
        }
    }
}

struct ModePicker: View {
    @ObservedObject var editor: DocumentEditor

    var body: some View {
        Picker("Mode", selection: Binding(get: { editor.mode }, set: { editor.choose($0) })) {
            ForEach(EditorMode.allCases) { mode in
                Text(mode.title).help(mode.help).tag(Optional(mode))
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }
}

struct ModeToolbar: View {
    @ObservedObject var editor: DocumentEditor
    @State private var revision = 0

    var body: some View {
        switch editor.mode {
        case .annotate:
            _bar(AnnotateToolbar(editor: editor), AnnotateOptions(editor: editor, revision: revision))
        case .edit:
            let session = editor.session(EditSession.self)
            _bar(EditToolbar(editor: editor, session: session), EditOptions(session: session))
        case .forms:
            let session = editor.session(FormsSession.self)
            _bar(FormsToolbar(editor: editor, session: session), FormsOptions(session: session))
        case .scan:
            let session = editor.session(ScanSession.self)
            _bar(ScanToolbar(editor: editor, session: session), ScanOptions(editor: editor, session: session))
        case .measure:
            let session = editor.session(MeasureSession.self)
            _bar(MeasureToolbar(editor: editor, session: session), MeasureOptions(editor: editor, session: session))
        case nil:
            EmptyView()
        }
    }

    private func _bar(_ tools: some View, _ options: some View) -> some View {
        let flow = FlowLayout(lineHeight: _controlHeight)
        return VStack(spacing: 0) {
            flow { tools }
            Divider()
            flow { options }
        }
        .labelStyle(.tool)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar)
        .onReceive(editor.pageChanged) { _ in revision &+= 1 }
    }
}

struct FlowLayout: SwiftUI.Layout {
    var spacing: CGFloat = 12
    var lineSpacing: CGFloat = 6
    var lineHeight: CGFloat = 0
    var inset = EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12)

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let lines = _lines(proposal, subviews)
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
        let limit = max((proposal.width ?? .infinity) - inset.leading - inset.trailing, 0)
        let height = proposal.height.map { max($0 - inset.top - inset.bottom, 0) }
        let empty = Line(height: lineHeight)
        var lines: [Line] = []
        var line = empty
        for (index, view) in subviews.enumerated() {
            var size = view.sizeThatFits(.unspecified)
            if size.width > limit { size = view.sizeThatFits(ProposedViewSize(width: limit, height: height)) }
            if !line.items.isEmpty, line.width + spacing + size.width > limit {
                lines.append(line)
                line = empty
            }
            line.width += (line.items.isEmpty ? 0 : spacing) + size.width
            line.height = max(line.height, size.height)
            line.items.append((index, size))
        }
        return lines + [line]
    }
}

struct ToolButton: View {
    private let title: Text
    private let symbol: String
    private let role: Role

    private enum Role {
        case action(active: Bool, () -> Void)
        case toggle(Binding<Bool>)
        case select(Bool, () -> Void)
    }

    init(_ title: LocalizedStringKey, symbol: String, active: Bool = false, action: @escaping () -> Void) {
        self.init(Text(title), symbol: symbol, role: .action(active: active, action))
    }

    init(_ title: LocalizedStringKey, symbol: String, isOn: Binding<Bool>) {
        self.init(Text(title), symbol: symbol, role: .toggle(isOn))
    }

    init(_ title: LocalizedStringKey, symbol: String, selected: Bool, toggle: @escaping () -> Void) {
        self.init(Text(title), symbol: symbol, role: .select(selected, toggle))
    }

    init(_ title: some StringProtocol, symbol: String, selected: Bool, toggle: @escaping () -> Void) {
        self.init(Text(title), symbol: symbol, role: .select(selected, toggle))
    }

    private init(_ title: Text, symbol: String, role: Role) {
        self.title = title
        self.symbol = symbol
        self.role = role
    }

    var body: some View {
        Group {
            switch role {
            case let .action(active, action):
                Button(action: action) { _label }
                    .tint(active ? .accentColor : nil)
                    .accessibilityAddTraits(active ? .isSelected : [])
            case let .toggle(isOn):
                Toggle(isOn: isOn) { _label }
            case let .select(selected, toggle):
                Toggle(isOn: Binding(get: { selected }, set: { _ in toggle() })) { _label }
            }
        }
        .tool(title)
    }

    private var _label: some View {
        Label { title } icon: { Image(systemName: symbol) }
    }
}

struct ToolDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor))
            .frame(width: 1, height: 18)
    }
}

extension View {
    func tool(_ help: Text) -> some View {
        buttonStyle(.borderless)
            .menuStyle(.borderlessButton)
            .toggleStyle(.button)
            .fixedSize()
            .padding(.horizontal, 4)
            .frame(height: _controlHeight)
            .help(help)
    }
}

struct ToolLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack {
            configuration.icon.frame(height: _lineHeight)
            configuration.title
        }
    }
}

extension LabelStyle where Self == ToolLabelStyle {
    static var tool: Self {
        ToolLabelStyle()
    }
}

@MainActor private let _controlHeight = NSButton(title: "", target: nil, action: nil).intrinsicContentSize.height
@MainActor private let _lineHeight = NSLayoutManager().defaultLineHeight(for: .systemFont(ofSize: NSFont.systemFontSize))
