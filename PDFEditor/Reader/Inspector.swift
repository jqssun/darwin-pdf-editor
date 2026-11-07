import SwiftUI
import UniformTypeIdentifiers

enum InspectorTab: CaseIterable, Identifiable {
    case format
    case info
    case crop
    case security
    case search

    var id: Self {
        self
    }

    var title: LocalizedStringKey {
        switch self {
        case .format: "Format"
        case .info: "File Info"
        case .crop: "Crop"
        case .security: "Security"
        case .search: "Search"
        }
    }

    var symbol: String {
        switch self {
        case .format: "paintbrush"
        case .info: "doc"
        case .crop: "crop"
        case .security: "lock"
        case .search: "magnifyingglass"
        }
    }
}

struct InspectorView: View {
    @ObservedObject var model: ReaderModel

    var body: some View {
        VStack(spacing: 0) {
            Picker("Inspector", selection: $model.inspectorTab) {
                ForEach(model.inspectorTabs) { tab in
                    Image(systemName: tab.symbol)
                        .accessibilityLabel(tab.title)
                        .help(tab.title)
                        .tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(8)
            if let editor = model.editor {
                switch model.inspectorTab {
                case .format: FormatView(editor: editor).environmentObject(model)
                case .info: FileInfoView(model: model, editor: editor)
                case .crop: CropPanel(marquee: editor.marquee, doc: editor.doc)
                case .security: SecurityView(model: model, editor: editor)
                case .search: SearchPanel(model: model, search: editor.search)
                }
            } else {
                Spacer()
            }
        }
    }
}

struct FormatPanel: View {
    @ObservedObject var model: ReaderModel

    var body: some View {
        if let editor = model.editor {
            FormatView(editor: editor).environmentObject(model)
        }
    }
}

private struct FormatView: View {
    @ObservedObject var editor: DocumentEditor

    var body: some View {
        Form {
            Section { ModeOptions(editor: editor) }
        }
        .formStyle(.grouped)
        #if os(macOS)
        .toggleStyle(.checkbox)
        #endif
    }
}

private struct FileInfoView: View {
    @ObservedObject var model: ReaderModel
    @ObservedObject var editor: DocumentEditor

    var body: some View {
        let doc = editor.doc
        Form {
            Section {
                LabeledContent("File Name", value: model.fileURL?.lastPathComponent ?? model.fileName)
                LabeledContent("Document Type", value: UTType.pdf.localizedDescription ?? "")
            }
            Section {
                LabeledContent("PDF Version", value: doc.version)
                LabeledContent("Page Count", value: doc.pageCount, format: .number)
                if let page = doc.page(at: model.currentPage) {
                    LabeledContent("Page Size", value: Self._size(page.displaySize))
                }
            }
            Section {
                InfoField(title: "Title", key: "Title", editor: editor)
                InfoField(title: "Author", key: "Author", editor: editor)
                InfoField(title: "Subject", key: "Subject", editor: editor)
                LabeledContent("PDF Producer") { Self._text(doc.info("Producer")) }
                LabeledContent("Content Creator") { Self._text(doc.info("Creator")) }
                LabeledContent("Creation Date") { Self._date(doc.info("CreationDate")) }
                LabeledContent("Modification Date") { Self._date(doc.info("ModDate")) }
            }
        }
        .formStyle(.grouped)
    }

    private static func _size(_ points: CGSize) -> String {
        let unit: UnitLength = Locale.current.isMetric ? .centimeters : .inches
        let length = { Measurement(value: $0 / 72, unit: UnitLength.inches).converted(to: unit) }
        let digits = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0 ... 2))
        let width = length(points.width).value.formatted(digits)
        let height = length(points.height).formatted(.measurement(width: .wide, usage: .asProvided, numberFormatStyle: digits))
        return String(localized: "\(width) × \(height)")
    }

    private static func _text(_ text: String?) -> Text {
        text.map { Text(verbatim: $0) } ?? Text("-")
    }

    private static func _date(_ text: String?) -> Text {
        guard let date = text.flatMap(PDFDate.date) else { return Text("-") }
        return Text(date, format: Date.FormatStyle(date: .abbreviated, time: .shortened))
    }
}

private struct InfoField: View {
    let title: LocalizedStringKey
    let key: String
    @ObservedObject var editor: DocumentEditor
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        let stored = editor.doc.info(key) ?? ""
        FormTextField(title, text: $draft, prompt: Text("-"))
            .multilineTextAlignment(.trailing)
            .focused($focused)
            .onSubmit(_commit)
            .onChange(of: focused) { if $0 { editor.pending[key] = _commit } else { _end() } }
            .task(id: stored) { draft = stored }
            .onDisappear(perform: _end)
    }

    private func _end() {
        editor.pending[key] = nil
        _commit()
    }

    private func _commit() {
        guard draft != editor.doc.info(key) ?? "" else { return }
        editor.perform(String(localized: "Change Document Info")) { editor.doc.setInfo(key, draft) }
    }
}

private struct SecurityView: View {
    @ObservedObject var model: ReaderModel
    @ObservedObject var editor: DocumentEditor

    var body: some View {
        let doc = editor.doc
        let permissions = doc.permissions
        Form {
            Section {
                LabeledContent("Encrypted") { Text(doc.isEncrypted ? "Yes" : "No" as LocalizedStringKey) }
            }
            Section {
                ForEach(Permission.allCases) { permission in
                    let allowed = permission.allowed(in: permissions)
                    LabeledContent(permission.title) {
                        Image(systemName: allowed ? "checkmark.circle" : "xmark.circle")
                            .foregroundStyle(allowed ? .green : .red)
                            .accessibilityLabel(allowed ? "Allowed" : "Not Allowed" as LocalizedStringKey)
                    }
                }
            } header: {
                HStack {
                    Text("Permissions")
                    Spacer()
                    Button("Edit") {
                        Task { await ExportActions(editor).editPermissions() }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}
