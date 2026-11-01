import SwiftUI

struct FormsToolbar: View {
    @ObservedObject var editor: DocumentEditor
    @EnvironmentObject private var model: ReaderModel
    @StateObject private var tools = FormsTools()

    var body: some View {
        HStack(spacing: 6) {
            _toggle(tools.text, "Text", icon: "character.textbox")
            SignatureButton(editor: editor)
            _toggle(tools.date, "Date", icon: "calendar")
            if editor.tool === tools.date {
                _dateFormat
            }
            _toggle(tools.checkmark, "Checkmark", icon: "checkmark")
            _toggle(tools.cross, "Cross", icon: "xmark")
            Button {
                StampPicker.present(editor: editor)
            } label: {
                Label("Stamp", systemImage: "seal")
            }
            .help("Stamp")
            _toggle(tools.image, "Image", icon: "photo")
            Spacer()
            if let hint = _hint {
                Text(hint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Button {
                ExportActions(editor: editor, name: model.fileName).saveFlattened(suffix: String(localized: "(signed)"))
            } label: {
                Label("Export as Flattened", systemImage: "square.and.arrow.up")
            }
            .help("Export as Flattened")
        }
        .labelStyle(.titleAndIcon)
        .buttonStyle(.borderless)
    }

    private var _hint: LocalizedStringKey? {
        if editor.tool === tools.checkmark { return "Click a checkbox to insert a checkmark" }
        if editor.tool === tools.cross { return "Click a checkbox to insert a cross" }
        return nil
    }

    private var _dateFormat: some View {
        Menu {
            ForEach(DatePresets.formats(), id: \.self) { format in
                Button(DatePresets.string(Date(), format: format)) {
                    DatePresets.format = format
                    tools.objectWillChange.send()
                }
            }
        } label: {
            Text(DatePresets.string(Date(), format: DatePresets.format))
        }
        .help("Date Format")
        .fixedSize()
    }

    private func _toggle(_ tool: PageTool, _ title: LocalizedStringKey, icon: String) -> some View {
        let active = editor.tool === tool
        return Button {
            editor.use(active ? editor.pointer : tool)
        } label: {
            Label(title, systemImage: icon)
        }
        .help(title)
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
        .background(active ? Color.accentColor.opacity(0.2) : .clear, in: RoundedRectangle(cornerRadius: 6))
    }
}
