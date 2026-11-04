import SwiftUI

struct FormsToolbar: View {
    @ObservedObject var editor: DocumentEditor
    @ObservedObject var session: FormsSession

    var body: some View {
        ForEach(FormsTool.allCases) { tool in
            ToolButton(tool.title, symbol: tool.symbol, selected: session.tool == tool) { session.toggle(tool) }
        }
    }
}

struct FormsOptions: View {
    @ObservedObject var editor: DocumentEditor
    @ObservedObject var session: FormsSession

    var body: some View {
        if session.tool == .date {
            _dateFormat
        } else if let hint = session.tool?.hint {
            Text(hint).foregroundStyle(.secondary)
        }
    }

    private var _dateFormat: some View {
        LabeledContent("Date Format") {
            Menu {
                ForEach(DatePresets.formats(), id: \.self) { format in
                    Button(DatePresets.string(Date(), format: format)) {
                        DatePresets.format = format
                        session.objectWillChange.send()
                    }
                }
            } label: {
                Text(DatePresets.string(Date(), format: DatePresets.format))
            }
        }
    }
}

extension FormsTool {
    var hint: LocalizedStringKey? {
        switch self {
        case .checkmark: "Click a checkbox to insert a checkmark"
        case .cross: "Click a checkbox to insert a cross"
        default: nil
        }
    }

    var hasOptions: Bool {
        self == .date || hint != nil
    }
}
