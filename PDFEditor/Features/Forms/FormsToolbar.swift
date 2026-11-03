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
        }
        if let hint = _hint {
            Text(hint).foregroundStyle(.secondary)
        }
    }

    private var _hint: LocalizedStringKey? {
        switch session.tool {
        case .checkmark: "Click a checkbox to insert a checkmark"
        case .cross: "Click a checkbox to insert a cross"
        default: nil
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
            .fixedSize()
        }
    }
}
