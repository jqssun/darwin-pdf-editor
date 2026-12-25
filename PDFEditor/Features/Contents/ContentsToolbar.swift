import SwiftUI

struct ContentsToolbar: View {
    @ObservedObject var editor: DocumentEditor
    @ObservedObject var session: ContentsSession

    var body: some View {
        ForEach(ContentsTool.allCases) { tool in
            ToolButton(tool.title, symbol: tool.symbol, selected: session.tool == tool) { session.toggle(tool) }
        }
        ScanProgress(scan: session.scan)
    }
}

struct ContentsOptions: View {
    @ObservedObject var editor: DocumentEditor
    @ObservedObject var session: ContentsSession

    var body: some View {
        switch session.tool {
        case .headerFooter: HeaderFooterOptions(editor: editor, tool: session.headerFooter)
        case let tool?: Section { _controls(tool) }
        case nil: EmptyView()
        }
    }

    @ViewBuilder private func _controls(_ tool: ContentsTool) -> some View {
        switch tool {
        case .text: TextControls(session: session)
        case .image: ImageControls(session: session, tool: session.image)
        case .redact: RedactControls(session: session)
        case let .scan(tool): ScanOptions(editor: editor, scan: session.scan, tool: tool)
        case .headerFooter: EmptyView()
        }
    }
}

private struct TextControls: View {
    @ObservedObject var session: ContentsSession
    @AppStorage(ContentsSettings.lines) private var lines = false

    var body: some View {
        SegmentedPicker("Edit", selection: $lines) {
            Text("Paragraph").tag(false)
            Text("Line").tag(true)
        }
        .help("Hold Option to switch")
        TextStyleControls(style: TextStyle(
            family: Binding(get: { session.typing.font.familyName ?? "" }, set: { session.apply(.family($0)) }),
            size: Binding(get: { Double(session.typing.font.pointSize) }, set: { session.apply(.size(CGFloat(max(1, $0)))) }),
            bold: Binding(get: { session.typing.bold }, set: { session.apply(.bold($0)) }),
            italic: Binding(get: { session.typing.italic }, set: { session.apply(.italic($0)) }),
            color: Binding(get: { RGBA(session.typing.color) }, set: { session.apply(.color($0.platform)) }),
            alignment: Binding(get: { TextAlign(session.typing.alignment) }, set: { session.apply(.alignment($0.ns)) })
        ))
        if session.text.isEditing {
            RotateControls { session.text.rotate(left: $0) }
            Toggle("Vertical Text", isOn: Binding(get: { session.text.isVertical }, set: { session.text.orient(vertical: $0) }))
        }
        FontNotes(tool: session.text)
    }
}

private struct FontNotes: View {
    @ObservedObject var tool: ContentTextTool

    var body: some View {
        ForEach(tool.substitutions, id: \.self) { item in
            Label {
                VStack(alignment: .leading) {
                    Text("\(item.font) shown in \(item.substitute)")
                    Text(item.reason.title).foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: "textformat.alt")
            }
        }
    }
}

private struct RotateControls: View {
    let rotate: (_ left: Bool) -> Void

    var body: some View {
        HStack {
            Button { rotate(true) } label: { Label("Rotate Left", systemImage: "rotate.left") }.rowButton()
            Button { rotate(false) } label: { Label("Rotate Right", systemImage: "rotate.right") }.rowButton()
        }
    }
}

private struct ImageControls: View {
    @ObservedObject var session: ContentsSession
    let tool: ContentImageTool

    var body: some View {
        if let crop = tool.crop {
            CropControls(crop: crop, editor: session.editor)
        } else if tool.selected == nil {
            Text("Select an area on a page for a new image to be inserted.")
                .foregroundStyle(.secondary)
        } else {
            RotateControls { tool.rotate(left: $0) }
            Button { tool.startCrop() } label: { Label("Crop", systemImage: "crop") }
            Button { Task { await tool.replace() } } label: { Label("Replace", systemImage: "photo.on.rectangle.angled") }
            Button { tool.delete() } label: { Label("Delete", systemImage: "trash") }
        }
    }
}

private struct RedactControls: View {
    @ObservedObject var session: ContentsSession

    var body: some View {
        SegmentedPicker("Redact", selection: $session.redactStyle) {
            Text("Erase").help("Removes selected sensitive content, leaving white space").tag(RedactStyle.erase)
            Text("Blackout").help("Replaces selected sensitive content with black boxes").tag(RedactStyle.blackout)
        }
        FindRedactControls(session: session)
    }
}
