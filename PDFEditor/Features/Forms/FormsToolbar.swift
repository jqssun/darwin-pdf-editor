import SwiftUI

struct FormsToolbar: View {
    @ObservedObject var editor: DocumentEditor
    @ObservedObject var session: FormsSession

    var body: some View {
        HStack(spacing: 2) {
            ForEach(FormsTool.allCases) { tool in
                // signature opens picker first so toggle would flip on before pick
                if tool == .signature {
                    ToolButton(tool.title, symbol: tool.symbol, active: session.tool == tool) { session.toggle(tool) }
                } else {
                    ToolButton(tool.title, symbol: tool.symbol, selected: session.tool == tool) { session.toggle(tool) }
                }
            }
        }
    }
}

struct FormsOptions: View {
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
        .help("Date Format")
        .fixedSize()
    }
}
