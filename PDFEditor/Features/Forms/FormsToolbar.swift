import SwiftUI

struct FormsToolbar: View {
    @ObservedObject var editor: DocumentEditor
    @ObservedObject var session: FormsSession

    var body: some View {
        ForEach(FormsTool.allCases) { tool in
            let button = ToolButton(tool.title, symbol: tool.symbol, selected: session.tool == tool) { session.toggle(tool) }
            if tool == .signature { button.popoverAnchor(session.anchor) } else { button }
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
        MenuPicker("Date Format", selection: Binding(get: { DatePresets.format }, set: {
            DatePresets.format = $0
            session.objectWillChange.send()
        })) {
            ForEach(DatePresets.formats().including(DatePresets.format), id: \.self) { format in
                Text(DatePresets.string(Date(), format: format)).tag(format)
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
