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

    var body: some View {
        if editor.mode != nil {
            VStack(spacing: 0) {
                FlowLayout { ModeTools(editor: editor) }
                Divider()
                FlowLayout { ModeOptions(editor: editor) }
            }
            .menuStyle(.borderlessButton)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.bar)
        }
    }
}

struct FlowLayout: SwiftUI.Layout {
    var spacing: CGFloat = 12
    var lineSpacing: CGFloat = 6
    var inset = EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12)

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

private struct ModeTools: View {
    @ObservedObject var editor: DocumentEditor

    var body: some View {
        switch editor.mode {
        case .annotate: AnnotateToolbar(editor: editor)
        case .edit: EditToolbar(editor: editor, session: editor.session(EditSession.self))
        case .forms: FormsToolbar(editor: editor, session: editor.session(FormsSession.self))
        case .scan: ScanToolbar(editor: editor, session: editor.session(ScanSession.self))
        case .measure: MeasureToolbar(editor: editor, session: editor.session(MeasureSession.self))
        case nil: EmptyView()
        }
    }
}

private struct ModeOptions: View {
    @ObservedObject var editor: DocumentEditor
    @State private var revision = 0

    var body: some View {
        Group {
            switch editor.mode {
            case .annotate: AnnotateOptions(editor: editor, revision: revision)
            case .edit: EditOptions(editor: editor, session: editor.session(EditSession.self))
            case .forms: FormsOptions(editor: editor, session: editor.session(FormsSession.self))
            case .scan: ScanOptions(editor: editor, session: editor.session(ScanSession.self))
            case .measure: MeasureOptions(editor: editor, session: editor.session(MeasureSession.self))
            case nil: EmptyView()
            }
        }
        .onReceive(editor.pageChanged) { _ in revision &+= 1 }
    }
}

struct ToolButton: View {
    private let title: Text
    private let symbol: String
    private let role: Role

    private enum Role {
        case action(() -> Void)
        case toggle(Binding<Bool>)
    }

    init(_ title: LocalizedStringKey, symbol: String, action: @escaping () -> Void) {
        self.init(Text(title), symbol: symbol, role: .action(action))
    }

    init(_ title: LocalizedStringKey, symbol: String, isOn: Binding<Bool>) {
        self.init(Text(title), symbol: symbol, role: .toggle(isOn))
    }

    init(_ title: LocalizedStringKey, symbol: String, selected: Bool, toggle: @escaping () -> Void) {
        self.init(Text(title), symbol: symbol, role: .toggle(Binding(get: { selected }, set: { _ in toggle() })))
    }

    init(_ title: some StringProtocol, symbol: String, selected: Bool, toggle: @escaping () -> Void) {
        self.init(Text(title), symbol: symbol, role: .toggle(Binding(get: { selected }, set: { _ in toggle() })))
    }

    private init(_ title: Text, symbol: String, role: Role) {
        self.title = title
        self.symbol = symbol
        self.role = role
    }

    var body: some View {
        Group {
            switch role {
            case let .action(action):
                Button(action: action) { _label }
            case let .toggle(isOn):
                Toggle(isOn: isOn) { _label }
            }
        }
        .toggleStyle(.button)
        .buttonStyle(.borderless)
        .help(title)
    }

    private var _label: some View {
        Label { title } icon: { Image(systemName: symbol) }
    }
}
