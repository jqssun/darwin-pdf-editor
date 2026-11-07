import SwiftUI

enum EditorMode: CaseIterable, Identifiable {
    case annotate
    case edit
    case forms
    case scan
    case measure
    case pages

    var id: Self {
        self
    }

    var title: String {
        switch self {
        case .annotate: String(localized: "Annotate")
        case .edit: String(localized: "Edit")
        case .forms: String(localized: "Forms")
        case .scan: String(localized: "Scan")
        case .measure: String(localized: "Measure")
        case .pages: String(localized: "Pages")
        }
    }

    var symbol: String {
        switch self {
        case .annotate: "highlighter"
        case .edit: "pencil"
        case .forms: "list.bullet.rectangle"
        case .scan: "doc.viewfinder"
        case .measure: "ruler"
        case .pages: "doc.on.doc"
        }
    }

    var help: String {
        switch self {
        case .annotate: String(localized: "Annotation tools")
        case .edit: String(localized: "Edit tools")
        case .forms: String(localized: "Form tools")
        case .scan: String(localized: "Scan tools")
        case .measure: String(localized: "Measure tools")
        case .pages: String(localized: "Page tools")
        }
    }
}

struct ModeToolbar: View {
    @ObservedObject var editor: DocumentEditor
    var sheet = false
    var compact = false
    var format: (@MainActor @Sendable () -> Void)?

    var body: some View {
        if let mode = sheet ? .pages : editor.mode {
            ToolStrip {
                if compact, !sheet {
                    ToolButton(ToolbarEntry.selection.title, symbol: ToolbarEntry.selection.symbol, selected: editor.tool === editor.marquee) {
                        editor.toggleMarquee()
                    }
                }
            } content: {
                ModeTools(editor: editor, mode: mode)
            } trailing: {
                if compact { UndoButton(undo: editor.undoManager) }
            }
            .environment(\.showFormat, compact && editor.hasOptions ? format : nil)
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
    private static var spacing: CGFloat {
        12
    }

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
        _Flow(spacing: Self.spacing, lineSpacing: 6, inset: Self.inset) {
            leading
            content
            trailing
        }
    }
    #else
    private var _row: some View {
        HStack(spacing: 0) {
            leading.padding(.leading, Self.inset.leading)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Self.spacing) { content }
                    .padding(Self.inset)
                    .frame(maxHeight: .infinity)
            }
            trailing.padding(.trailing, Self.inset.trailing)
        }
        .dynamicTypeSize(...DynamicTypeSize.large)
    }
    #endif
}

private struct UndoButton: View {
    let undo: UndoManager
    @State private var able = false

    var body: some View {
        Button { undo.undo() } label: {
            Label("Undo", systemImage: "arrow.uturn.backward")
        }
        .buttonStyle(.borderless)
        .disabled(!able)
        .onAppear { able = undo.canUndo }
        .onReceive(
            NotificationCenter.default.publisher(for: .NSUndoManagerCheckpoint, object: undo)
                .merge(with: NotificationCenter.default.publisher(for: .NSUndoManagerDidUndoChange, object: undo))
                .merge(with: NotificationCenter.default.publisher(for: .NSUndoManagerDidRedoChange, object: undo))
        ) { _ in able = undo.canUndo }
    }
}

private struct _FormatKey: EnvironmentKey {
    static let defaultValue: (@MainActor @Sendable () -> Void)? = nil
}

extension EnvironmentValues {
    var showFormat: (@MainActor @Sendable () -> Void)? {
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
    let mode: EditorMode

    var body: some View {
        switch mode {
        case .annotate: AnnotateToolbar(editor: editor)
        case .edit: EditToolbar(editor: editor, session: editor.session(EditSession.self))
        case .forms: FormsToolbar(editor: editor, session: editor.session(FormsSession.self))
        case .scan: ScanToolbar(editor: editor, session: editor.session(ScanSession.self))
        case .measure: MeasureToolbar(editor: editor, session: editor.session(MeasureSession.self))
        case .pages: PageButtons(editor: editor, session: editor.session(PagesSession.self))
        }
    }
}

extension DocumentEditor {
    var hasOptions: Bool {
        switch mode {
        case .annotate: AnnotatePane(self) != nil
        case .edit: session(EditSession.self).tool != nil
        case .forms: session(FormsSession.self).tool?.hasOptions == true
        case .scan: session(ScanSession.self).tool != nil
        case .measure: true
        case .pages: session(PagesSession.self).tool != nil
        case nil: false
        }
    }
}

struct ModeOptions: View {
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
            case .pages: PagesOptions(editor: editor, session: editor.session(PagesSession.self))
            case nil: EmptyView()
            }
        }
        .onReceive(editor.pageChanged) { _ in revision &+= 1 }
    }
}

struct ToolButton: View {
    private let title: String
    private let symbol: String
    private let selected: Bool
    private let toggle: () -> Void

    init(_ title: some StringProtocol, symbol: String, selected: Bool, toggle: @escaping () -> Void) {
        self.title = String(title)
        self.symbol = symbol
        self.selected = selected
        self.toggle = toggle
    }

    @Environment(\.showFormat) private var format

    var body: some View {
        HStack(spacing: 4) {
            Toggle(isOn: Binding(get: { selected }, set: { _ in toggle() })) {
                Label(title, systemImage: symbol)
            }
            .toggleStyle(.button)
            .buttonStyle(.borderless)
            .help(title)
            if selected, let format {
                Button(action: format) {
                    Label(InspectorTab.format.title, systemImage: "slider.horizontal.3")
                }
                .buttonStyle(.borderless)
                .labelStyle(.iconOnly)
            }
        }
    }
}

extension Array where Element: Equatable {
    func including(_ element: Element) -> Self {
        contains(element) ? self : self + [element]
    }
}
