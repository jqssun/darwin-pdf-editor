import SwiftUI

@MainActor
enum HeaderFooterMenu {
    static var feed: MenuNode {
        .feed(String(localized: "Header and Footer")) {
            guard let model = ReaderController.main?.model, let editor = model.editor else { return [] }
            return _nodes(editor, current: model.currentPage)
        }
    }

    private static func _nodes(_ editor: DocumentEditor, current: Int) -> [MenuNode] {
        let session = editor.session(PagesSession.self)
        let numbers = session.has(HeaderFooter.Mode.numbers.marks), bates = session.has(HeaderFooter.Mode.bates.marks)
        let texts = session.has(HeaderFooter.Mode.text.marks)
        let open = { (mode: HeaderFooter.Mode) in HeaderFooterSheet.present(mode, editor: editor, current: current) }
        return [
            .action(numbers ? String(localized: "Edit Page Numbers…") : String(localized: "Add Page Numbers…")) { open(.numbers) },
            .action(bates ? String(localized: "Edit Bates Numbers…") : String(localized: "Add Bates Numbers…")) { open(.bates) },
            .action(texts ? String(localized: "Edit Text…") : String(localized: "Add Text…")) { open(.text) },
            .divider,
            bates
                ? _remove(String(localized: "Remove Bates Numbers"), .bates, enabled: true, editor: editor)
                : _remove(String(localized: "Remove Page Numbers"), .numbers, enabled: numbers, editor: editor),
            _remove(String(localized: "Remove Header and Footer Text"), .text, enabled: texts, editor: editor)
        ]
    }

    private static func _remove(_ title: String, _ mode: HeaderFooter.Mode, enabled: Bool, editor: DocumentEditor) -> MenuNode {
        .action(title, enabled: enabled) {
            do {
                try editor.perform(title) { try HeaderFooter.remove(mode.marks, from: editor.doc) }
            } catch {
                Platform.beep()
            }
        }
    }
}

struct HeaderFooterSheet: View {
    static let recentsKey = "PDFEditor.pages.recentTexts"

    let editor: DocumentEditor
    let current: Int
    let close: () -> Void
    private let title: String
    private let texts: Bool
    @State private var job: HeaderFooter.Job
    @State private var range = PageRange.all
    @State private var from: Int
    @State private var to: Int
    @State private var recents: [String]
    @State private var preview: CGImage?
    @Environment(\.displayScale) private var scale

    static func present(_ mode: HeaderFooter.Mode, editor: DocumentEditor, current: Int) {
        Sheet.present { HeaderFooterSheet(mode: mode, editor: editor, current: current, close: $0) }
    }

    init(mode: HeaderFooter.Mode, editor: DocumentEditor, current: Int, close: @escaping () -> Void) {
        self.editor = editor
        self.current = current
        self.close = close
        let session = editor.session(PagesSession.self)
        texts = session.has(HeaderFooter.Mode.text.marks)
        title = switch (mode, session.has(mode.marks)) {
        case (.text, true): String(localized: "Edit Text")
        case (.text, false): String(localized: "Add Text")
        case (_, true): String(localized: "Edit Page Numbers")
        case (_, false): String(localized: "Add Page Numbers")
        }
        _job = State(initialValue: HeaderFooter.Job(mode: mode, style: .stored))
        _from = State(initialValue: current + 1)
        _to = State(initialValue: editor.doc.pageCount)
        _recents = State(initialValue: UserDefaults.standard.stringArray(forKey: Self.recentsKey) ?? [])
    }

    var body: some View {
        _arranged
            .task(id: _Preview(job: job, pages: _pages)) { preview = _render() }
            .onDisappear { job.style.store() }
    }

    #if os(macOS)
    private var _arranged: some View {
        HStack(alignment: .top, spacing: 20) {
            VStack(alignment: .leading, spacing: 12) {
                Text(title)
                    .font(.headline)
                _groups
            }
            .frame(width: 360)
            VStack(alignment: .leading, spacing: 12) {
                Text("Preview")
                    .font(.headline)
                _image
                    .frame(width: Self._box, height: Self._box)
                Spacer()
                _buttons
            }
        }
        .padding(20)
    }

    private func _group(_ title: LocalizedStringKey, @ViewBuilder _ content: () -> some View) -> some View {
        GroupBox(title, content: content)
    }

    private func _form(@ViewBuilder _ content: () -> some View) -> some View {
        Form(content: content)
    }
    #else
    private var _arranged: some View {
        NavigationView {
            Form {
                _groups
                Section("Preview") {
                    _image
                        .frame(maxWidth: .infinity)
                        .frame(height: Self._box)
                }
                Section {
                    _buttons
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
        }
        .navigationViewStyle(.stack)
    }

    private func _group(_ title: LocalizedStringKey, @ViewBuilder _ content: () -> some View) -> some View {
        Section(title, content: content)
    }

    private func _form(@ViewBuilder _ content: () -> some View) -> some View {
        content()
    }
    #endif

    @ViewBuilder private var _groups: some View {
        _group("Pages Range") {
            PageRangePicker(range: $range, from: $from, to: $to, count: editor.doc.pageCount)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        if job.mode == .text {
            _group("Text") { _text }
        } else {
            _group("Format Options") { _form { _format } }
        }
        _group("Layout And Font Options") { _form { _layout } }
    }

    @ViewBuilder private var _image: some View {
        Group {
            if let preview {
                Image(decorative: preview, scale: scale)
                    .resizable()
                    .scaledToFit()
                    .border(Color.separator)
            }
        }
    }

    private var _buttons: some View {
        HStack {
            Spacer()
            Button("Cancel", role: .cancel, action: close)
                .keyboardShortcut(.cancelAction)
            Button("Apply", action: _apply)
                .keyboardShortcut(.defaultAction)
                .disabled(!_ready)
        }
    }

    private static let _box: CGFloat = 240

    private struct _Preview: Equatable {
        let job: HeaderFooter.Job
        let pages: [Int]
    }

    private struct _Spot: Hashable {
        let top: Bool
        let alignment: TextAlign
    }

    @ViewBuilder private var _format: some View {
        if job.mode == .numbers {
            MenuPicker("Style", selection: $job.format.style) {
                ForEach(PageLabel.Style.allCases, id: \.self) { style in
                    Text((1 ... 3).map(style.format).formatted(.list(type: .and, width: .narrow))).tag(style)
                }
            }
        }
        TextField("Prefix", text: $job.format.prefix)
        TextField("Suffix", text: $job.format.suffix)
        TextField("Number of digits:", value: $job.format.digits, format: .number)
        LabeledContent("Start Page Numbering With") {
            StepperField(value: $job.format.start, range: 1 ... Int.max, format: .number)
        }
        Toggle("Show Page Count", isOn: $job.format.count)
    }

    private var _text: some View {
        VStack(alignment: .leading) {
            TextField("Enter text", text: $job.text)
            HStack {
                Menu("Insert Date") {
                    ForEach([DateFormatter.Style.short, .medium, .long], id: \.self) { style in
                        let date = DateFormatter.localizedString(from: Date(), dateStyle: style, timeStyle: .none)
                        Button(date) { job.text += date }
                    }
                }
                Menu("Recents") {
                    ForEach(recents, id: \.self) { recent in
                        Button(recent) { job.text = recent }
                    }
                    if !recents.isEmpty { Divider() }
                    Button("Clear Recents") {
                        recents = []
                        UserDefaults.standard.removeObject(forKey: Self.recentsKey)
                    }
                    .disabled(recents.isEmpty)
                }
            }
            .fixedSize()
            if texts {
                Toggle("Replace the previous text", isOn: $job.replace)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var _layout: some View {
        MenuPicker("Position", selection: _spot) {
            Section("Top") { _spots(top: true) }
            Section("Bottom") { _spots(top: false) }
        }
        FontControls(
            family: Binding(get: { job.style.platformFont.familyName ?? "" }, set: { _change(.family($0)) }),
            size: Binding(get: { job.style.size }, set: { _change(.size(CGFloat(max(1, $0)))) }),
            bold: Binding(get: { job.style.platformFont.isBold }, set: { _change(.bold($0)) }),
            italic: Binding(get: { job.style.platformFont.isItalic }, set: { _change(.italic($0)) })
        )
        LabeledContent("Text Color") {
            ColorWell(color: $job.style.color)
        }
        LabeledContent("Margins") {
            Grid(alignment: .leading) {
                GridRow {
                    _margin("Top", \.top)
                    _margin("Bottom", \.bottom)
                }
                GridRow {
                    _margin("Left", \.left)
                    _margin("Right", \.right)
                }
            }
        }
    }

    private var _spot: Binding<_Spot> {
        Binding {
            _Spot(top: job.style.top, alignment: job.style.alignment)
        } set: {
            job.style.top = $0.top
            job.style.alignment = $0.alignment
        }
    }

    private func _spots(top: Bool) -> some View {
        ForEach(
            [(TextAlign.left, String(localized: "Left")), (.center, String(localized: "Center")), (.right, String(localized: "Right"))],
            id: \.0
        ) {
            Text($0.1).tag(_Spot(top: top, alignment: $0.0))
        }
    }

    @ViewBuilder
    private func _margin(_ title: LocalizedStringKey, _ side: WritableKeyPath<HeaderFooter.Insets, Double>) -> some View {
        Text(title)
        StepperField(value: $job.style.margins[dynamicMember: side], range: 0 ... .greatestFiniteMagnitude, format: .number)
        Text("mm")
    }

    private func _change(_ change: ContentTextChange) {
        let font = change.apply(to: job.style.platformFont)
        job.style.font = font.fontName
        job.style.size = font.pointSize
    }

    private var _pages: [Int] {
        range.pages(count: editor.doc.pageCount, current: current, from: from, to: to)
    }

    private var _ready: Bool {
        !_pages.isEmpty && (job.mode != .text || !job.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private func _render() -> CGImage? {
        let pages = _pages
        guard let index = pages.contains(current) ? current : pages.first, let page = editor.doc.page(at: index) else { return nil }
        let label = job.label(at: index, first: pages.first ?? index, count: editor.doc.pageCount)
        guard let data = page.standalone(after: { try HeaderFooter.write(job, label: label, on: page) }),
              let pdf = PageRaster.open(data) else { return nil }
        let size = pdf.displaySize
        return PageRaster.render(pdf, dpi: 72 * scale * Self._box / max(size.width, size.height, 1), gray: false)
    }

    private func _apply() {
        let job = job, pages = _pages, doc = editor.doc
        if job.mode == .text {
            recents = [job.text] + recents.filter { $0 != job.text }
            UserDefaults.standard.set(recents, forKey: Self.recentsKey)
        }
        do {
            try editor.perform(title) { try HeaderFooter.apply(job, to: pages, in: doc) }
        } catch {
            Platform.beep()
        }
        close()
    }
}
