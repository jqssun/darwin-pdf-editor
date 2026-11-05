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
            JobProgress(job: job)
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
                PageRangeSheet(title: tool.name, count: editor.doc.pageCount, current: model.currentPage) {
                    if tool == .recognize {
                        LabeledContent("Language") {
                            LanguageMenu(session: session)
                        }
                        OCRLevelPicker(session: session)
                    }
                } apply: { pages in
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
        MenuPicker("Text Recognition (OCR) Level", selection: $session.level) {
            Text("Accurate").tag(OCRLevel.accurate)
            Text("Fast").tag(OCRLevel.fast)
        }
    }
}
