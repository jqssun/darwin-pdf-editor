import SwiftUI

struct EditToolbar: View {
    @ObservedObject var editor: DocumentEditor
    @ObservedObject var session: EditSession

    var body: some View {
        ForEach(EditTool.allCases) { tool in
            ToolButton(tool.title, symbol: tool.symbol, selected: session.tool == tool) { session.toggle(tool) }
        }
    }
}

struct EditOptions: View {
    @ObservedObject var editor: DocumentEditor
    @ObservedObject var session: EditSession

    var body: some View {
        if let tool = session.tool {
            switch tool {
            case .text: TextControls(session: session)
            case .image: ImageControls(session: session, tool: session.image)
            case .link: LinkControls(session: session, tool: session.link).id(session.link.selected)
            case .redact: RedactControls(session: session)
            }
        }
    }
}

private struct TextControls: View {
    @ObservedObject var session: EditSession
    @AppStorage(EditSettings.lines) private var lines = false

    var body: some View {
        let style = session.typing
        Picker("Edit By", selection: $lines) {
            Text("Paragraph").tag(false)
            Text("Line").tag(true)
        }
        .pickerStyle(.segmented)
        .fixedSize()
        .help("Hold Option to switch")
        TextStyleControls(
            family: Binding(get: { style.font.familyName ?? "" }, set: { session.apply(.family($0)) }),
            size: Binding(get: { Double(style.font.pointSize) }, set: { session.apply(.size(CGFloat(max(1, $0)))) }),
            bold: Binding(get: { style.bold }, set: { session.apply(.bold($0)) }),
            italic: Binding(get: { style.italic }, set: { session.apply(.italic($0)) }),
            alignment: Binding(get: { TextAlign(style.alignment) }, set: { session.apply(.alignment($0.ns)) })
        )
        LabeledContent("Text Color") {
            ColorWell(color: Binding(get: { RGBA(style.color) }, set: { session.apply(.color($0.ns)) }))
        }
        if session.text.isEditing {
            RotateControls { session.text.rotate(left: $0) }
            ToolButton(
                "Vertical Text",
                symbol: "arrow.left.and.right.text.vertical",
                isOn: Binding(get: { session.text.isVertical }, set: { session.text.orient(vertical: $0) })
            )
        }
    }
}

private struct RotateControls: View {
    let rotate: (_ left: Bool) -> Void

    var body: some View {
        ToolButton("Rotate Left", symbol: "rotate.left") { rotate(true) }
        ToolButton("Rotate Right", symbol: "rotate.right") { rotate(false) }
    }
}

private struct ImageControls: View {
    @ObservedObject var session: EditSession
    let tool: ContentImageTool

    var body: some View {
        if let crop = tool.crop {
            CropControls(crop: crop, editor: session.editor)
        } else if tool.selected == nil {
            Text("Select an area on a page for a new image to be inserted.")
                .foregroundStyle(.secondary)
        } else {
            RotateControls { tool.rotate(left: $0) }
            ToolButton("Crop", symbol: "crop") { tool.startCrop() }
            ToolButton("Replace", symbol: "photo.badge.arrow.down") { tool.replace() }
            ToolButton("Delete", symbol: "trash") { tool.delete() }
        }
    }
}

private struct LinkControls: View {
    @ObservedObject var session: EditSession
    let tool: LinkTool
    @State private var web: Bool
    @State private var url: String
    @State private var page: Int

    init(session: EditSession, tool: LinkTool) {
        self.session = session
        self.tool = tool
        _web = State(initialValue: tool
            .target == nil && (tool.url != nil || UserDefaults.standard.integer(forKey: EditSettings.linkType) == 2))
        _url = State(initialValue: tool.url ?? "https://")
        _page = State(initialValue: (tool.target ?? 0) + 1)
    }

    var body: some View {
        if tool.selected == nil {
            Text("Select an area or text on a page for a link to be inserted.")
                .foregroundStyle(.secondary)
        } else {
            Picker("Link to", selection: $web) {
                Text("Page").tag(false)
                Text("Web").tag(true)
            }
            .pickerStyle(.segmented)
            .fixedSize()
            if web {
                LabeledContent("Web URL") {
                    TextField("Web URL", text: $url)
                        .labelsHidden()
                        .frame(width: 220)
                        .onSubmit { tool.link(to: url) }
                }
            } else {
                LabeledContent("Landing Page") {
                    TextField("Landing Page", value: $page, format: .number)
                        .labelsHidden()
                        .frame(width: 50)
                        .onSubmit { tool.link(toPage: page - 1) }
                }
                Button(tool.picking ? "Select destination area" : "Select Destination") { tool.pickDestination() }
                    .help("Navigate through the PDF for the target page and select the destination area.")
                Text(_summary).foregroundStyle(.secondary)
            }
            ToolButton("Delete", symbol: "trash") { tool.delete() }
        }
    }

    private var _summary: String {
        if let target = tool.target { return String(localized: "to Page \(target + 1)") }
        if let url = tool.url { return String(localized: "to \(url)") }
        return String(localized: "No Destination")
    }
}

private struct RedactControls: View {
    @ObservedObject var session: EditSession

    var body: some View {
        Picker("Redact", selection: $session.redactStyle) {
            Text("Erase").help("Removes selected sensitive content, leaving white space").tag(RedactStyle.erase)
            Text("Blackout").help("Replaces selected sensitive content with black boxes").tag(RedactStyle.blackout)
        }
        .pickerStyle(.segmented)
        .fixedSize()
        Button("Find and Redact…") { FindRedact.present(session.editor) }
    }
}
