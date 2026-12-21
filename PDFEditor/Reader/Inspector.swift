import SwiftUI
import UniformTypeIdentifiers

enum InspectorTab: CaseIterable, Identifiable {
    case info
    case crop
    case security
    case search

    var id: Self {
        self
    }

    var title: LocalizedStringKey {
        switch self {
        case .info: "File Info"
        case .crop: "Crop"
        case .security: "Security"
        case .search: "Search"
        }
    }

    var symbol: String {
        switch self {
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
        if model.showsFormat {
            FormatPanel(model: model)
        } else {
            _tabs
        }
    }

    @ViewBuilder private var _tabs: some View {
        #if os(macOS)
        VStack(spacing: 0) {
            _picker.padding(8)
            _content
        }
        #else
        _content
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { _picker }
            }
        #endif
    }

    private var _picker: some View {
        Picker("Inspector", selection: $model.inspectorTab) {
            ForEach(InspectorTab.allCases) { tab in
                Image(systemName: tab.symbol)
                    .accessibilityLabel(tab.title)
                    .help(tab.title)
                    .tag(tab)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }

    @ViewBuilder private var _content: some View {
        if let editor = model.editor {
            switch model.inspectorTab {
            case .info: FileInfoView(model: model, editor: editor)
            case .crop: CropPanel(marquee: editor.marquee, doc: editor.doc)
            case .security: SecurityView(editor: editor)
            case .search: SearchPanel(model: model, search: editor.search)
            }
        } else {
            Spacer()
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
        _body
        #if os(iOS)
            .navigationTitle(editor.optionsTitle ?? ToolbarEntry.format.title)
            .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    @ViewBuilder private var _body: some View {
        if editor.hasOptions {
            Form {
                ModeOptions(editor: editor)
            }
            .formStyle(.grouped)
            #if os(macOS)
            .toggleStyle(.checkbox)
            #endif
        } else {
            Text("No Format Options")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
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
                InfoField(title: "PDF Producer", key: "Producer", editor: editor)
                InfoField(title: "Content Creator", key: "Creator", editor: editor)
                InfoDate(title: "Creation Date", key: "CreationDate", editor: editor)
                InfoDate(title: "Modification Date", key: "ModDate", editor: editor)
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
}

private struct InfoField: View {
    let title: LocalizedStringKey
    let key: String
    @ObservedObject var editor: DocumentEditor

    var body: some View {
        CommitField(title, key: key, value: editor.doc.info(key) ?? "", editor: editor) { draft in
            editor.changeInfo(key, draft.isEmpty ? nil : .text(draft))
            return true
        }
    }
}

private struct InfoDate: View {
    let title: LocalizedStringKey
    let key: String
    @ObservedObject var editor: DocumentEditor

    var body: some View {
        if let date = editor.doc.info(key).flatMap(PDFDate.date) {
            DatePicker(title, selection: Binding(get: { date }, set: { editor.changeInfo(key, PDFDate.value($0)) }))
        } else {
            LabeledContent(title) {
                Button("Add") { editor.changeInfo(key, PDFDate.value(Date())) }
            }
        }
    }
}

private extension DocumentEditor {
    func changeInfo(_ key: String, _ value: PDFValue?) {
        perform(String(localized: "Change Document Info")) { doc.setInfo(key, value) }
    }
}

private struct SecurityView: View {
    @ObservedObject var editor: DocumentEditor
    @State private var draft: ProtectionDraft

    init(editor: DocumentEditor) {
        self.editor = editor
        _draft = State(initialValue: ProtectionDraft(permissions: editor.doc.permissions))
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("Encrypted") { Text(editor.doc.isEncrypted ? "Yes" : "No" as LocalizedStringKey) }
            }
            Section {
                Toggle("Require Password to Open Document", isOn: $draft.locks)
                Group {
                    SecureField("Password", text: $draft.user)
                    SecureField("Verify", text: $draft.userCheck)
                }
                .disabled(!draft.locks)
            }
            Section("Permissions") {
                ForEach(Permission.allCases) { Toggle($0.title, isOn: $draft[$0]) }
            }
            Section {
                SecureField("Owner Password", text: $draft.owner)
                SecureField("Verify", text: $draft.ownerCheck)
            }
            Section {
                Button("Save As…") {
                    let protection = draft.protection
                    Task { await ExportActions(editor).saveProtected(protection) }
                }
                .disabled(draft.problem != nil)
            } footer: {
                if let problem = draft.problem { Text(problem) }
            }
        }
        .formStyle(.grouped)
    }
}
