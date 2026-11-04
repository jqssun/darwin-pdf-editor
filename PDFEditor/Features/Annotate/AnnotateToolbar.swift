import SwiftUI

struct AnnotateToolbar: View {
    @ObservedObject var editor: DocumentEditor
    @ObservedObject private var settings = AnnotateSettings.shared

    var body: some View {
        ForEach(Array(AnnotateGroup.allCases.enumerated()), id: \.offset) { index, group in
            HStack {
                if index > 0 {
                    Divider()
                }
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
        case .stamp:
            ToolButton(tool.title, symbol: tool.symbol, selected: _active(tool)) { StampPicker.present(editor: editor, settings: settings) }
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
}

struct AnnotateOptions: View {
    @ObservedObject var editor: DocumentEditor
    let revision: Int
    @ObservedObject private var settings = AnnotateSettings.shared

    var body: some View {
        switch AnnotatePane(editor) {
        case let .crop(crop):
            CropControls(crop: crop.crop, editor: editor)
        case let .tool(tool, kind):
            if tool.button == .shapes {
                Picker(
                    "Shape",
                    selection: Binding(get: { settings.shape }, set: { Annotate.select($0, editor: editor, settings: settings) })
                ) {
                    ForEach(ShapeKind.allCases, id: \.self) { shape in
                        Label(shape.title, systemImage: shape.symbol).tag(shape)
                    }
                }
            }
            if let box = tool as? TextBoxTool {
                TextBoxControls(tool: box, settings: box.settings, editor: editor)
            } else {
                StyleControls(kind: kind, params: Binding(get: { settings[kind] }, set: { settings[kind] = $0 }))
            }
            if kind == .pen {
                Toggle("Variable Width", isOn: Binding(get: { settings[.pen].variable }, set: { settings[.pen].variable = $0 }))
                    .help("Vary Line Width with Pressure")
            }
            if tool.button == .underline {
                Toggle("Squiggly", isOn: Binding(get: { settings.squiggly }, set: {
                    settings.squiggly = $0
                    editor.use(Annotate.make(.underline, settings: settings), in: .annotate)
                }))
            }
            if let polygon = tool as? PolygonTool {
                VertexBanner(editor: editor, tool: polygon)
            }
        case let .annotation(annotation, kind):
            StyleControls(kind: kind, params: Binding(
                get: { ToolParams(annotation, kind: kind, base: settings[kind]) },
                set: { next in Properties.change(annotation, editor: editor) { next.apply(to: $0, kind: kind) } }
            ))
        case nil:
            EmptyView()
        }
    }
}

@MainActor
enum AnnotatePane {
    case crop(CropTool)
    case tool(AnnotatingTool, ToolKind)
    case annotation(Annot, ToolKind)

    init?(_ editor: DocumentEditor) {
        if let crop = editor.tool as? CropTool {
            self = .crop(crop)
        } else if let tool = Annotate.active(in: editor) {
            guard let kind = tool.params else { return nil }
            self = .tool(tool, kind)
        } else if let annotation = editor.pointer.selected, annotation.page != nil, let kind = ToolKind(annotation) {
            self = .annotation(annotation, kind)
        } else {
            return nil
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
        if kind.hasColor, kind != .text {
            LabeledContent(kind.isShape ? "Border Color" : "Color") {
                ColorWell(color: $params.color)
            }
        }
        if kind.hasFill {
            LabeledContent(kind == .text ? "Background Color" : "Fill Color") {
                ColorWell(color: $params.fill)
            }
        }
        if kind.hasHatch {
            HatchControls(hatch: $params.hatch)
        }
        if kind.hasWidth {
            LabeledContent("Line Width") {
                Menu {
                    ForEach(ToolParams.widths, id: \.self) { width in
                        Button("\(Int(width)) pt") { params.width = width }
                    }
                } label: {
                    Text("\(params.width, specifier: "%g") pt")
                }
            }
        }
        if kind.hasBorder {
            Picker("Border Style", selection: $params.border) {
                ForEach(kind.borders, id: \.self) { Text($0.title).tag($0) }
            }
        }
        if kind.hasOpacity {
            LabeledContent("Opacity") {
                Menu {
                    ForEach(ToolParams.opacities, id: \.self) { opacity in
                        Button("\(Int(opacity * 100))%") { params.opacity = opacity }
                    }
                } label: {
                    Text("\(Int(params.opacity * 100))%")
                }
            }
        }
        if kind.hasBlend {
            Picker("Blend Mode", selection: $params.blend) {
                ForEach(BlendMode.offered.contains(params.blend) ? BlendMode.offered : BlendMode.offered + [params.blend], id: \.self) {
                    Text($0.title).tag($0)
                }
            }
        }
        if kind == .text {
            TextStyleControls(style: TextStyle(
                family: $params.font,
                size: $params.fontSize,
                bold: $params.bold,
                italic: $params.italic,
                underline: $params.underline,
                strike: $params.strike,
                color: $params.color,
                alignment: $params.alignment,
                alignments: [.left, .center, .right]
            ))
        }
        if kind == .eraser {
            Slider(value: $params.size, in: 4 ... 80) {
                Text("Eraser Size")
                Text("\(params.size, specifier: "%.0f") pt")
            }
            Toggle("Magic Eraser", isOn: $params.magic)
                .help("Erase Whole Strokes on Touch")
        }
    }
}

private struct HatchControls: View {
    @Binding var hatch: Hatch?
    @ObservedObject private var settings = AnnotateSettings.shared

    var body: some View {
        LabeledContent("Hatch Pattern") {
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
        }
        Button {
            guard let next = hatch?.rotated else { return }
            hatch = next
            settings.hatches = settings.hatches.map { $0.type == next.type ? next : $0 }
        } label: {
            Label("Rotate Hatch Pattern", systemImage: "rotate.left")
        }
        .disabled(hatch?.type.rotates != true)
    }
}
