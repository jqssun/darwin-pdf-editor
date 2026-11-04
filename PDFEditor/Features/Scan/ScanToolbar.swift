import SwiftUI

struct ScanToolbar: View {
    @ObservedObject var editor: DocumentEditor
    @ObservedObject var session: ScanSession

    var body: some View {
        HStack {
            ForEach(ScanTool.allCases) { tool in
                ToolButton(tool.name, symbol: tool.icon, selected: session.tool == tool) { session.toggle(tool) }
            }
        }
        .alert(
            session.notice ?? "",
            isPresented: Binding(get: { session.notice != nil }, set: { if !$0 { session.notice = nil } })
        ) {
            Button("OK") { session.notice = nil }
        }
        if let job = session.job {
            ScanProgress(job: job)
        }
    }
}

struct ScanOptions: View {
    @ObservedObject var editor: DocumentEditor
    @ObservedObject var session: ScanSession
    @EnvironmentObject private var model: ReaderModel
    @State private var sheet: ScanTool?

    var body: some View {
        if let tool = session.tool {
            Group {
                _options(tool)
            }
            .disabled(session.job != nil)
        }
    }

    @ViewBuilder private func _options(_ tool: ScanTool) -> some View {
        switch tool {
        case .enhance:
            EnhanceOptions(session: session)
            _apply(tool)
                .disabled(!session.enhance.isValid)
                .help("Applies color filter, removes distortion and sets page size")
        case .split:
            _apply(tool).help("Splits double-page scans in two separate pages.")
        case .crop:
            _apply(tool).help("Crops pages to their content. Drag the frame to adjust.")
        case .margins:
            LabeledContent("Color") {
                ColorWell(color: $session.fill)
            }
            _apply(tool).help("Fills page margins with color to free up space for notes and improve your printing experience.")
        case .recognize:
            Text(_status)
                .font(.caption)
                .foregroundStyle(.secondary)
            LabeledContent("Language") {
                LanguageMenu(session: session)
            }
            OCRLevelPicker(session: session)
            _apply(tool)
        }
    }

    private func _apply(_ tool: ScanTool) -> some View {
        Button(tool.action) { sheet = tool }
            .sheet(item: $sheet) { tool in
                ScanPagesSheet(tool: tool, session: session, count: editor.doc.pageCount, current: model.currentPage) { pages in
                    session.run(tool, on: pages)
                }
            }
    }

    private var _status: LocalizedStringKey {
        let number = model.currentPage + 1
        guard let page = editor.doc.page(at: model.currentPage) else { return "" }
        return session.recognizer.hasText(page) ? "Page \(number) already has selectable text." : "There is no selectable text on page \(number)."
    }
}

private struct ScanProgress: View {
    @ObservedObject var job: ScanJob

    var body: some View {
        HStack(spacing: 8) {
            ProgressView(value: Double(job.done), total: Double(max(job.total, 1)))
                .frame(width: 100)
            Text(_status)
                .font(.caption)
                .monospacedDigit()
            Button("Cancel") { job.cancel() }
                .disabled(job.cancelled || job.finishing)
        }
    }

    private var _status: LocalizedStringKey {
        if job.cancelled { return "Cancelling…" }
        if job.finishing { return "Finishing…" }
        return "Processing page \(min(job.done + 1, job.total)) of \(job.total)"
    }
}

struct LanguageMenu: View {
    @ObservedObject var session: ScanSession

    var body: some View {
        Menu {
            ForEach(session.available, id: \.self) { language in
                Toggle(TextRecognizer.name(of: language), isOn: Binding(
                    get: { session.languages.contains(language) },
                    set: { session.toggle(language, on: $0) }
                ))
            }
        } label: {
            Text(session.languages.map(TextRecognizer.name).formatted(.list(type: .and, width: .narrow)))
        }
    }
}

struct OCRLevelPicker: View {
    @ObservedObject var session: ScanSession

    var body: some View {
        Picker("Text Recognition (OCR) Level", selection: $session.level) {
            Text("Accurate").tag(OCRLevel.accurate)
            Text("Fast").tag(OCRLevel.fast)
        }
    }
}

private struct ScanPagesSheet: View {
    let tool: ScanTool
    @ObservedObject var session: ScanSession
    let count: Int
    let current: Int
    let apply: ([Int]) -> Void
    @Environment(\.dismiss) private var dismiss
    @AppStorage(ScanSession.rangeKey) private var range = PageRange.all
    @State private var from = 1
    @State private var to = 1

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(tool.name)
                .font(.headline)
            Picker("Apply to:", selection: $range) {
                Text("All Pages").tag(PageRange.all)
                Text("Current Page").tag(PageRange.current)
                Text("Custom Range").tag(PageRange.custom)
            }
            .pickerStyle(.radioGroup)
            HStack {
                Text("Pages from:")
                _field($from)
                Text("to")
                _field($to)
            }
            .disabled(range != .custom)
            if tool == .recognize {
                LabeledContent("Language") {
                    LanguageMenu(session: session)
                }
                OCRLevelPicker(session: session)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Apply") {
                    apply(_pages)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(_pages.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 340)
        .onAppear {
            from = current + 1
            to = count
        }
    }

    private var _pages: [Int] {
        range.pages(count: count, current: current, from: from, to: to)
    }

    private func _field(_ value: Binding<Int>) -> some View {
        Stepper(value: value, in: 1 ... max(count, 1)) {
            TextField("", value: value, format: .number)
                .frame(width: 48)
        }
    }
}
