import SwiftUI

struct AnnotateToolbar: View {
    @ObservedObject var editor: DocumentEditor
    @ObservedObject private var settings = AnnotateSettings.shared
    @State private var stamp = PopoverAnchor()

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
            ToolButton(tool.title, symbol: tool.symbol, selected: _active(tool)) {
                StampPicker.present(editor: editor, settings: settings, from: stamp)
            }
            .popoverAnchor(stamp)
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
                MenuPicker(
                    "Shape",
                    selection: Binding(get: { settings.shape }, set: { Annotate.select($0, editor: editor, settings: settings) })
                ) {
                    ForEach(ShapeKind.allCases.filter(\.isOffered), id: \.self) { shape in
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
        if kind.hasIcon {
            MenuPicker("Icon", selection: $params.icon) {
                ForEach(NoteIcon.allCases, id: \.self) { icon in
                    Label { Text(icon.title) } icon: { Image(platformImage: icon.swatch(params.color)) }
                        .tag(icon.rawValue)
                }
                if NoteIcon(rawValue: params.icon) == nil {
                    Text(verbatim: params.icon).tag(params.icon)
                }
            }
        }
        if kind.hasHatch {
            HatchControls(hatch: $params.hatch)
        }
        if kind.hasWidth {
            MenuPicker("Line Width", selection: $params.width) {
                ForEach(ToolParams.widths.including(params.width), id: \.self) { Text("\($0, specifier: "%g") pt").tag($0) }
            }
        }
        if kind.hasBorder {
            MenuPicker("Border Style", selection: $params.border) {
                ForEach(kind.borders, id: \.self) { Text($0.title).tag($0) }
            }
        }
        if kind.hasOpacity {
            MenuPicker("Opacity", selection: $params.opacity) {
                ForEach(ToolParams.opacities.including(params.opacity), id: \.self) { Text("\(Int($0 * 100))%").tag($0) }
            }
        }
        if kind.hasBlend {
            MenuPicker("Blend Mode", selection: $params.blend) {
                ForEach(BlendMode.offered.including(params.blend), id: \.self) {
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
            let size = Text("\(params.size, specifier: "%.0f") pt")
            #if os(macOS)
            Slider(value: $params.size, in: 4 ... 80) {
                Text("Eraser Size")
                size
            }
            #else
            LabeledContent("Eraser Size") { size }
            Slider(value: $params.size, in: 4 ... 80) { Text("Eraser Size") }
            #endif
            Toggle("Magic Eraser", isOn: $params.magic)
                .help("Erase Whole Strokes on Touch")
        }
    }
}

private struct HatchControls: View {
    @Binding var hatch: Hatch?
    @ObservedObject private var settings = AnnotateSettings.shared

    var body: some View {
        MenuPicker("Hatch Pattern", selection: $hatch) {
            Text("No Hatch").tag(Hatch?.none)
            ForEach(settings.hatches.map { $0.type == hatch?.type ? hatch ?? $0 : $0 }, id: \.self) { option in
                Label { Text(option.type.title) } icon: { Image(platformImage: option.swatch) }
                    .tag(Optional(option))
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
