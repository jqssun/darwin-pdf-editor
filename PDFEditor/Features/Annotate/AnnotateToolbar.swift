import SwiftUI

struct AnnotateToolbar: View {
    @ObservedObject var editor: DocumentEditor
    @ObservedObject private var settings = AnnotateSettings.shared

    var body: some View {
        ForEach(Array(AnnotateGroup.allCases.enumerated()), id: \.offset) { index, group in
            if index > 0 {
                ToolDivider()
            }
            HStack(spacing: 2) {
                ForEach(group.tools, id: \.self) { _button($0) }
            }
        }
    }

    @ViewBuilder private func _button(_ tool: AnnotateTool) -> some View {
        switch tool {
        case .underline:
            _toggle(tool, symbol: settings.squiggly ? "scribble" : tool.symbol)
        case .shapes:
            _toggle(tool, symbol: settings.shape.symbol)
            _variants(tool) {
                ForEach(ShapeKind.allCases, id: \.self) { shape in
                    Button { Annotate.select(shape, editor: editor, settings: settings) } label: {
                        Label(shape.title, systemImage: shape.symbol)
                    }
                }
            }
        case .stamp:
            ToolButton(tool.title, symbol: tool.symbol, active: _active(tool)) { StampPicker.present(editor: editor, settings: settings) }
        default:
            _toggle(tool, symbol: tool.symbol)
        }
    }

    private func _active(_ tool: AnnotateTool) -> Bool {
        Annotate.active(in: editor)?.button == tool
    }

    private func _toggle(_ tool: AnnotateTool, symbol: String) -> some View {
        ToolButton(tool.title, symbol: symbol, selected: _active(tool)) { Annotate.toggle(tool, editor: editor, settings: settings) }
    }

    private func _variants(_ tool: AnnotateTool, @ViewBuilder _ items: () -> some View) -> some View {
        Menu(content: items) { EmptyView() }
            .tool(Text(tool.title))
            .accessibilityLabel(tool.title)
    }
}

struct AnnotateOptions: View {
    @ObservedObject var editor: DocumentEditor
    let revision: Int
    @ObservedObject private var settings = AnnotateSettings.shared

    var body: some View {
        _properties
        if let tool = editor.tool as? PolygonTool {
            VertexBanner(editor: editor, tool: tool)
        }
    }

    @ViewBuilder private var _properties: some View {
        if let crop = editor.tool as? CropTool {
            CropControls(crop: crop.crop, editor: editor)
        } else if let tool = Annotate.active(in: editor) {
            if let box = tool as? TextBoxTool {
                TextBoxControls(tool: box, settings: box.settings, editor: editor)
            } else if let kind = tool.params {
                StyleControls(kind: kind, params: Binding(get: { settings[kind] }, set: { settings[kind] = $0 }))
            }
            if tool.params == .pen {
                Toggle("Variable Width", isOn: Binding(get: { settings[.pen].variable }, set: { settings[.pen].variable = $0 }))
                    .help("Vary Line Width with Pressure")
            }
            if tool.button == .underline {
                Toggle("Squiggly", isOn: Binding(get: { settings.squiggly }, set: {
                    settings.squiggly = $0
                    editor.use(Annotate.make(.underline, settings: settings), in: .annotate)
                }))
            }
        } else if let annotation = editor.pointer.selected, annotation.page != nil, let kind = ToolKind(annotation) {
            StyleControls(kind: kind, params: Binding(
                get: { ToolParams(annotation, kind: kind, base: settings[kind]) },
                set: { next in Properties.change(annotation, editor: editor) { next.apply(to: $0, kind: kind) } }
            ))
        }
    }
}

private struct TextBoxControls: View {
    @ObservedObject var tool: TextBoxTool
    @ObservedObject var settings: AnnotateSettings
    let editor: DocumentEditor

    var body: some View {
        StyleControls(kind: tool.kind, params: Binding(get: { tool.format }, set: { tool.format($0, editor: editor) }))
    }
}

struct StyleControls: View {
    let kind: ToolKind
    @Binding var params: ToolParams

    var body: some View {
        Group {
            if kind.hasColor {
                ColorWell(color: $params.color)
                    .help(kind.isShape ? "Border Color" : kind == .text ? "Text Color" : "Color")
            }
            if kind.hasFill {
                ColorWell(color: $params.fill)
                    .help(kind == .text ? "Background Color" : "Fill Color")
            }
            if kind.hasHatch {
                HatchControls(hatch: $params.hatch)
            }
            if kind.hasWidth {
                Menu {
                    ForEach(ToolParams.widths, id: \.self) { width in
                        Button("\(Int(width)) pt") { params.width = width }
                    }
                } label: {
                    Text("\(params.width, specifier: "%g") pt")
                }
                .fixedSize()
                .help("Line Width")
            }
            if kind.hasBorder {
                Picker("Border Style", selection: $params.border) {
                    ForEach(kind.borders, id: \.self) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                .help("Border Style")
            }
            if kind.hasOpacity {
                Menu {
                    ForEach(ToolParams.opacities, id: \.self) { opacity in
                        Button("\(Int(opacity * 100))%") { params.opacity = opacity }
                    }
                } label: {
                    Text("\(Int(params.opacity * 100))%")
                }
                .fixedSize()
                .help("Opacity")
            }
            if kind == .text {
                TextStyleControls(
                    family: $params.font,
                    size: $params.fontSize,
                    bold: $params.bold,
                    italic: $params.italic,
                    underline: $params.underline,
                    strike: $params.strike,
                    alignment: $params.alignment,
                    alignments: [.left, .center, .right]
                )
            }
            if kind == .eraser {
                Slider(value: $params.radius, in: 2 ... 40) { Text("Eraser Size") }
                    .frame(width: 160)
            }
        }
        .menuStyle(.borderlessButton)
    }
}

private struct HatchControls: View {
    @Binding var hatch: Hatch?
    @ObservedObject private var settings = AnnotateSettings.shared

    var body: some View {
        Menu {
            Button("No Hatch") { hatch = nil }
            ForEach(settings.hatches, id: \.self) { option in
                Button { hatch = option } label: {
                    Label { Text(option.type.title) } icon: { Image(nsImage: option.swatch) }
                }
            }
        } label: {
            if let hatch {
                Label { Text(hatch.type.title) } icon: { Image(nsImage: hatch.swatch) }
            } else {
                Text("No Hatch")
            }
        }
        .fixedSize()
        .help("Hatch Pattern")
        ToolButton("Rotate Hatch Pattern", symbol: "rotate.left") {
            guard let next = hatch?.rotated else { return }
            hatch = next
            settings.hatches = settings.hatches.map { $0.type == next.type ? next : $0 }
        }
        .disabled(hatch?.type.rotates != true)
    }
}
