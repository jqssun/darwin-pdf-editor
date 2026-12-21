import SwiftUI

struct HeaderFooterOptions: View {
    @ObservedObject var editor: DocumentEditor
    @ObservedObject var tool: HeaderFooterTool
    @EnvironmentObject private var model: ReaderModel
    @State private var preview: CGImage?
    @State private var revision = 0
    @Environment(\.displayScale) private var scale
    private var span = PageSpan()

    var body: some View {
        let marks = tool.marks
        Section {
            MenuPicker("Header and Footer", selection: $tool.job.mode, hidesLabel: true) {
                ForEach(HeaderFooter.Mode.allCases, id: \.self) { mode in
                    Text(mode.title(editing: mode.found(in: marks))).tag(mode)
                }
            }
            span.picker(count: editor.doc.pageCount, current: model.currentPage)
        }
        if tool.job.mode == .text {
            Section("Text") { _text(marks) }
        } else {
            Section("Format Options") { _format }
        }
        Section("Layout And Font Options") { _layout }
        Section("Margins") {
            _margin("Top", \.top)
            _margin("Bottom", \.bottom)
            _margin("Left", \.left)
            _margin("Right", \.right)
        }
        Section("Preview") { _image }
        Section { _actions(marks) }
    }

    private static let _box: CGFloat = 160

    private struct _Preview: Equatable {
        let job: HeaderFooter.Job
        let pages: [Int]
        let current: Int
        let revision: Int
    }

    private struct _Spot: Hashable {
        let top: Bool
        let alignment: TextAlign
    }

    private var _image: some View {
        Color.clear
            .frame(height: Self._box)
            .overlay {
                if let preview {
                    Image(decorative: preview, scale: scale)
                        .resizable()
                        .scaledToFit()
                        .border(Color.separator)
                }
            }
            .task(id: _Preview(job: tool.job, pages: _pages, current: model.currentPage, revision: revision)) {
                preview = _render()
            }
            .onReceive(editor.pageChanged) { _ in revision &+= 1 }
    }

    @ViewBuilder private func _actions(_ marks: Set<HeaderFooter.Mark>) -> some View {
        let numbers = HeaderFooter.Mode.bates.found(in: marks) ? HeaderFooter.Mode.bates : .numbers
        Button("Apply") { tool.apply(to: _pages) }
            .disabled(!_ready)
        Button(numbers.removal) { tool.remove(numbers) }
            .disabled(!numbers.found(in: marks))
        Button(HeaderFooter.Mode.text.removal) { tool.remove(.text) }
            .disabled(!HeaderFooter.Mode.text.found(in: marks))
    }

    @ViewBuilder private var _format: some View {
        if tool.job.mode == .numbers {
            MenuPicker("Style", selection: $tool.job.format.style) {
                ForEach(PageLabel.Style.allCases, id: \.self) { style in
                    Text((1 ... 3).map(style.format).formatted(.list(type: .and, width: .narrow))).tag(style)
                }
            }
        }
        FormTextField("Prefix", text: $tool.job.format.prefix)
        FormTextField("Suffix", text: $tool.job.format.suffix)
        NumberField("Number of Digits", value: $tool.job.format.digits, in: 0 ... 20)
        NumberField("Start Page Numbering With", value: $tool.job.format.start, in: 1 ... Int.max)
        Toggle("Show Page Count", isOn: $tool.job.format.count)
    }

    @ViewBuilder private func _text(_ marks: Set<HeaderFooter.Mark>) -> some View {
        TextField("Text", text: $tool.job.text, prompt: Text("Enter text"))
            .labelsHidden()
        #if os(macOS)
        HStack {
            _dateMenu
            _recentMenu
        }
        .fixedSize()
        #else
        _dateMenu
        _recentMenu
        #endif
        if HeaderFooter.Mode.text.found(in: marks) {
            Toggle("Replace the previous text", isOn: $tool.job.replace)
        }
    }

    private var _dateMenu: some View {
        Menu("Insert Date") {
            ForEach([DateFormatter.Style.short, .medium, .long], id: \.self) { style in
                let date = DateFormatter.localizedString(from: Date(), dateStyle: style, timeStyle: .none)
                Button(date) { tool.job.text += date }
            }
        }
    }

    private var _recentMenu: some View {
        Menu("Recents") {
            ForEach(tool.recents, id: \.self) { recent in
                Button(recent) { tool.job.text = recent }
            }
            if !tool.recents.isEmpty { Divider() }
            Button("Clear Recents") { tool.clearRecents() }
                .disabled(tool.recents.isEmpty)
        }
    }

    @ViewBuilder private var _layout: some View {
        MenuPicker("Position", selection: _spot) {
            Section("Top") { _spots(top: true) }
            Section("Bottom") { _spots(top: false) }
        }
        FontControls(
            family: Binding(get: { tool.job.style.platformFont.familyName ?? "" }, set: { _change(.family($0)) }),
            size: Binding(get: { tool.job.style.size }, set: { _change(.size(CGFloat(max(1, $0)))) }),
            bold: Binding(get: { tool.job.style.platformFont.isBold }, set: { _change(.bold($0)) }),
            italic: Binding(get: { tool.job.style.platformFont.isItalic }, set: { _change(.italic($0)) })
        )
        LabeledContent("Text Color") {
            ColorWell(color: $tool.job.style.color)
        }
    }

    private var _spot: Binding<_Spot> {
        Binding {
            _Spot(top: tool.job.style.top, alignment: tool.job.style.alignment)
        } set: {
            tool.job.style.top = $0.top
            tool.job.style.alignment = $0.alignment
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

    private func _margin(_ title: LocalizedStringKey, _ side: WritableKeyPath<HeaderFooter.Insets, Double>) -> some View {
        NumberField(title, value: $tool.job.style.margins[dynamicMember: side], in: 0 ... .greatestFiniteMagnitude, digits: 2, unit: String(localized: "mm"))
    }

    private func _change(_ change: ContentTextChange) {
        let font = change.apply(to: tool.job.style.platformFont)
        tool.job.style.font = font.fontName
        tool.job.style.size = font.pointSize
    }

    private var _pages: [Int] {
        span.pages(count: editor.doc.pageCount, current: model.currentPage)
    }

    private var _ready: Bool {
        !_pages.isEmpty && (tool.job.mode != .text || !tool.job.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private func _render() -> CGImage? {
        let pages = _pages, current = model.currentPage, job = tool.job
        guard let index = pages.contains(current) ? current : pages.first, let page = editor.doc.page(at: index) else { return nil }
        let label = job.label(at: index, first: pages.first ?? index, count: editor.doc.pageCount)
        guard let data = page.standalone(after: { try HeaderFooter.write(job, label: label, on: page) }),
              let pdf = PageRaster.open(data) else { return nil }
        let size = pdf.displaySize
        return PageRaster.render(pdf, dpi: 72 * scale * Self._box / max(size.width, size.height, 1), gray: false)
    }
}
