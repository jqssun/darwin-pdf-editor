import PDFKit
import SwiftUI

struct EditToolbar: View {
    @ObservedObject var editor: DocumentEditor
    @StateObject private var session: EditSession
    @AppStorage(EditSettings.tool) private var stored = EditTool.text.rawValue

    init(editor: DocumentEditor) {
        self.editor = editor
        _session = StateObject(wrappedValue: EditSession(editor: editor))
    }

    var body: some View {
        HStack(spacing: 12) {
            Picker("Tool", selection: Binding(get: { session.tool }, set: { session.choose($0) })) {
                ForEach(EditTool.allCases) { tool in
                    Label(tool.title, systemImage: tool.symbol).help(tool.title).tag(tool)
                }
            }
            .pickerStyle(.segmented)
            .labelStyle(.titleAndIcon)
            .labelsHidden()
            .fixedSize()
            Divider().frame(height: 18)
            switch session.tool {
            case .text: TextControls(session: session)
            case .image: ImageControls(session: session, tool: session.image)
            case .link: LinkControls(session: session, tool: session.link).id(session.link.selected.map(ObjectIdentifier.init))
            case .redact: RedactControls(session: session)
            }
            Spacer(minLength: 0)
        }
        .onAppear { session.choose(session.tool) }
        .onChange(of: stored) { _, value in
            if let tool = EditTool(rawValue: value), tool != session.tool { session.choose(tool) }
        }
    }
}

private struct TextControls: View {
    @ObservedObject var session: EditSession
    private let families = NSFontManager.shared.availableFontFamilies

    var body: some View {
        let style = session.typing
        Picker("Font Family", selection: Binding(get: { style.font.familyName ?? "" }, set: { session.apply(.family($0)) })) {
            ForEach(families, id: \.self) { Text($0).tag($0) }
        }
        .labelsHidden()
        .frame(width: 150)
        .help("Font")
        TextField(
            "Font Size",
            value: Binding(get: { Double(style.font.pointSize) }, set: { session.apply(.size(CGFloat(max(1, $0)))) }),
            format: .number.precision(.fractionLength(0 ... 1))
        )
        .labelsHidden()
        .frame(width: 44)
        .help("Font Size")
        Stepper(
            "Font Size",
            value: Binding(get: { Double(style.font.pointSize) }, set: { session.apply(.size(CGFloat(max(1, $0)))) }),
            in: 1 ... 400
        )
        .labelsHidden()
        Toggle(isOn: Binding(get: { style.bold }, set: { session.apply(.bold($0)) })) { Image(systemName: "bold") }
            .toggleStyle(.button)
            .help("Bold")
        Toggle(isOn: Binding(get: { style.italic }, set: { session.apply(.italic($0)) })) { Image(systemName: "italic") }
            .toggleStyle(.button)
            .help("Italic")
        ColorPicker("Text Color", selection: Binding(get: { Color(nsColor: style.color) }, set: { session.apply(.color(NSColor($0))) }))
            .labelsHidden()
            .help("Text Color")
        Picker("Alignment", selection: Binding(get: { style.alignment }, set: { session.apply(.alignment($0)) })) {
            Image(systemName: "text.alignleft").help("Left").tag(NSTextAlignment.left)
            Image(systemName: "text.aligncenter").help("Center").tag(NSTextAlignment.center)
            Image(systemName: "text.alignright").help("Right").tag(NSTextAlignment.right)
            Image(systemName: "text.justify").help("Justified").tag(NSTextAlignment.justified)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .help("Text Alignment")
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
            Button { tool.rotate(left: true) } label: { Label("Rotate Left", systemImage: "rotate.left") }
            Button { tool.rotate(left: false) } label: { Label("Rotate Right", systemImage: "rotate.right") }
            Button { tool.startCrop() } label: { Label("Crop", systemImage: "crop") }
            Button { tool.replace() } label: { Label("Replace", systemImage: "photo.badge.arrow.down") }
            Button(role: .destructive) { tool.delete() } label: { Label("Delete", systemImage: "trash") }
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
            Picker("Link to...", selection: $web) {
                Text("Link to Page").tag(false)
                Text("Link to Web").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            if web {
                TextField("Web URL", text: $url)
                    .frame(width: 220)
                    .onSubmit { tool.link(to: url) }
            } else {
                TextField("Landing page", value: $page, format: .number)
                    .frame(width: 50)
                    .onSubmit { tool.link(toPage: page - 1) }
                Button(tool.picking ? "Select destination area" : "Select Destination") { tool.pickDestination() }
                    .help("Navigate through the PDF for the target page and select the destination area.")
                Text(_summary).foregroundStyle(.secondary)
            }
            Button(role: .destructive) { tool.delete() } label: { Label("Delete", systemImage: "trash") }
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
        .labelsHidden()
        .fixedSize()
        Button("Find and Redact…") { FindRedact.present(session.editor) }
    }
}
