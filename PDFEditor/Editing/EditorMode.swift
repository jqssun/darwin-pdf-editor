import SwiftUI

enum EditorMode: CaseIterable, Identifiable {
    case annotate
    case edit
    case export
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
        case .export: "Export"
        case .forms: "Forms"
        case .scan: "Scan"
        case .measure: "Measure"
        }
    }

    var help: LocalizedStringKey {
        switch self {
        case .annotate: "Annotation tools"
        case .edit: "Edit tools"
        case .export: "Export tools"
        case .forms: "Form tools"
        case .scan: "Scan tools"
        case .measure: "Measure"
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
        if let mode = editor.mode {
            HStack(spacing: 12) {
                switch mode {
                case .annotate: AnnotateToolbar(editor: editor)
                case .edit: EditToolbar(editor: editor)
                case .export: ExportToolbar(editor: editor)
                case .forms: FormsToolbar(editor: editor)
                case .scan: ScanToolbar(editor: editor)
                case .measure: MeasureToolbar(editor: editor)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)
            .background(.bar)
        }
    }
}
