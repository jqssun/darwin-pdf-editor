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
    private var span = PageSpan()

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
            _range
            _apply
                .disabled(!scan.enhance.isValid)
                .help("Applies color filter, removes distortion and sets page size")
        case .crop:
            _range
            _apply.help("Crops pages to their content. Drag the frame to adjust.")
        case .margins:
            LabeledContent("Color") {
                ColorWell(color: $scan.fill)
            }
            _range
            _apply.help("Fills page margins with color to free up space for notes and improve printing.")
        case .split:
            _range
            _apply.help("Splits double-page scans in two separate pages.")
        case .recognize:
            Text(_status)
                .font(.caption)
                .foregroundStyle(.secondary)
            LabeledContent("Language") {
                LanguageMenu(scan: scan)
            }
            OCRLevelPicker(scan: scan)
            _range
            _apply
        }
    }

    private var _range: some View {
        span.picker(count: editor.doc.pageCount, current: model.currentPage)
    }

    private var _apply: some View {
        let pages = span.pages(count: editor.doc.pageCount, current: model.currentPage)
        return Button("Apply") { scan.run(tool, on: pages) }
            .disabled(pages.isEmpty)
    }

    private var _status: LocalizedStringKey {
        let number = model.currentPage + 1
        guard let page = editor.doc.page(at: model.currentPage) else { return "" }
        return switch scan.recognizer.text(of: page) {
        case .empty: "There is no selectable text on page \(number)."
        case .recognized: "Page \(number) has recognized text. Recognizing again replaces it."
        case .digital: "Page \(number) already has selectable text, so it’s skipped."
        }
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
