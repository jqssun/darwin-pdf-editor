import SwiftUI

struct FormsToolbar: View {
    @ObservedObject var editor: DocumentEditor
    @ObservedObject var session: FormsSession

    var body: some View {
        ForEach(FormsTool.allCases) { tool in
            ToolButton(tool.title, symbol: tool.symbol, help: tool.help, selected: session.tool == tool) { session.toggle(tool) }
        }
    }
}

struct FormsOptions: View {
    @ObservedObject var editor: DocumentEditor
    @State private var redraws = 0

    var body: some View {
        let pane = FormsPane(editor)
        if case let .field(widget)? = pane, !editor.doc.hasXFA {
            FieldProperties(editor: editor, widget: widget) { redraws += 1 }.id([widget.num, redraws])
        } else if let hint = _hint(pane) {
            Section {
                Text(hint).foregroundStyle(.secondary)
                if case .tool(.radio)? = pane { Text(_group).foregroundStyle(.secondary) }
            }
            if case .tool(.fill)? = pane {
                let session = editor.session(FormsSession.self)
                Button { session.clear() } label: { Label(FormsSession.clearTitle, systemImage: AnnotationsTool.eraser.symbol) }
                    .disabled(!session.canClear)
            }
        }
    }

    private var _group: String {
        editor.session(FormsSession.self).group.map { String(localized: "Adds to \($0.name).") } ?? String(localized: "Starts a new group.")
    }

    private func _hint(_ pane: FormsPane?) -> String? {
        switch pane {
        case .tool(.fill)?: FormsTool.fill.hint
        case _? where editor.doc.hasXFA: String(localized: "Fields in XFA forms can't be edited.")
        case let .tool(tool)?: tool.hint
        case .pointer?, .field?: Platform.tip(
                click: String(localized: "Click a field to select it. Drag it to move or drag a handle to resize."),
                tap: String(localized: "Tap a field to select it. Drag it to move or drag a handle to resize.")
            )
        case .fields?: String(localized: "Several fields selected. Drag to move them or press Delete to remove them.")
        case nil: nil
        }
    }
}
