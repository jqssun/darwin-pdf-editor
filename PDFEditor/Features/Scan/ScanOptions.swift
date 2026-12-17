import SwiftUI

struct ScanProgress: View {
    @ObservedObject var scan: ScanEngine

    var body: some View {
        if let job = scan.job {
            JobProgress(job: job)
        }
    }
}

struct ScanOptions: View {
    @ObservedObject var editor: DocumentEditor
    @ObservedObject var scan: ScanEngine
    let tool: ScanTool
    @EnvironmentObject private var model: ReaderModel
    @State private var sheet: ScanTool?

    var body: some View {
        Group {
            _options
        }
        .disabled(scan.job != nil)
    }

    @ViewBuilder private var _options: some View {
        switch tool {
        case .enhance:
            EnhanceOptions(scan: scan)
            _apply
                .disabled(!scan.enhance.isValid)
                .help("Applies color filter, removes distortion and sets page size")
        case .crop:
            _apply.help("Crops pages to their content. Drag the frame to adjust.")
        case .margins:
            LabeledContent("Color") {
                ColorWell(color: $scan.fill)
            }
            _apply.help("Fills page margins with color to free up space for notes and improve your printing experience.")
        case .split:
            _apply.help("Splits double-page scans in two separate pages.")
        case .recognize:
            Text(_status)
                .font(.caption)
                .foregroundStyle(.secondary)
            LabeledContent("Language") {
                LanguageMenu(scan: scan)
            }
            OCRLevelPicker(scan: scan)
            _apply
        }
    }

    private var _apply: some View {
        Button(tool.action) { sheet = tool }
            .sheet(item: $sheet) { tool in
                PageRangeSheet(title: tool.title, count: editor.doc.pageCount, current: model.currentPage) {
                    if tool == .recognize {
                        LabeledContent("Language") {
                            LanguageMenu(scan: scan)
                        }
                        OCRLevelPicker(scan: scan)
                    }
                } apply: { pages in
                    scan.run(tool, on: pages)
                }
            }
    }

    private var _status: LocalizedStringKey {
        let number = model.currentPage + 1
        guard let page = editor.doc.page(at: model.currentPage) else { return "" }
        return scan.recognizer.hasText(page)
            ? "Page \(number) already has selectable text."
            : "There is no selectable text on page \(number)."
    }
}

struct LanguageMenu: View {
    @ObservedObject var scan: ScanEngine

    var body: some View {
        Menu {
            ForEach(scan.available, id: \.self) { language in
                Toggle(TextRecognizer.name(of: language), isOn: Binding(
                    get: { scan.languages.contains(language) },
                    set: { scan.toggle(language, on: $0) }
                ))
            }
        } label: {
            Text(scan.languages.map(TextRecognizer.name).formatted(.list(type: .and, width: .narrow)))
        }
    }
}

struct OCRLevelPicker: View {
    @ObservedObject var scan: ScanEngine

    var body: some View {
        MenuPicker("Text Recognition (OCR) Level", selection: $scan.level) {
            Text("Accurate").tag(OCRLevel.accurate)
            Text("Fast").tag(OCRLevel.fast)
        }
    }
}
