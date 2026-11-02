import PDFKit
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
            _toggle(tool, symbol: settings.underline == .squiggly ? "scribble" : tool.symbol)
            _variants(tool) {
                ForEach(UnderlineStyle.allCases, id: \.self) { style in
                    Button(style.title) { Annotate.select(style, editor: editor, settings: settings) }
                }
            }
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

    /// chevron next to toggle picks variant
    private func _variants(_ tool: AnnotateTool, @ViewBuilder _ items: () -> some View) -> some View {
        Menu(content: items) { EmptyView() }
            .tool(Text(tool.title))
            .accessibilityLabel(tool.title)
    }
}

struct AnnotateOptions: View {
    @ObservedObject var editor: DocumentEditor
    // bumped on page changes since pointer selection isn't published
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
        } else if let annotation = editor.pointer.selected, annotation.page != nil, let kind = ToolKind(annotation) {
            StyleControls(kind: kind, params: Binding(
                get: { ToolParams(annotation, kind: kind, base: settings[kind]) },
                set: { next in
                    settings[kind].custom = next.custom
                    settings[kind].fillCustom = next.fillCustom
                    Properties.change(annotation, editor: editor) { next.apply(to: $0, kind: kind) }
                }
            ))
        }
    }
}

private struct TextBoxControls: View {
    @ObservedObject var tool: TextBoxTool
    // observed so defaults refresh while not editing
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
            if let palette = kind.palette {
                let title: LocalizedStringKey = kind.isShape ? "Border Color" : kind == .text ? "Text Color" : "Color"
                _color(palette, title: title, $params.color, $params.custom)
            }
            if let fill = kind.fillPalette {
                _color(fill, title: kind == .text ? "Background Color" : "Fill Color", $params.fill, $params.fillCustom)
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

    private func _color(_ palette: Palette, title: LocalizedStringKey, _ color: Binding<RGBA>, _ custom: Binding<RGBA>) -> some View {
        Group {
            if kind.isShape {
                ColorWell(color: color)
            } else {
                PaletteView(palette: palette, color: color, custom: custom)
            }
        }
        .help(title)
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

struct PaletteView: View {
    let palette: Palette
    @Binding var color: RGBA
    @Binding var custom: RGBA

    var body: some View {
        HStack(spacing: 4) {
            ForEach(palette.colors, id: \.self) { swatch in
                Swatch(color: swatch, selected: swatch.near(color)) { color = swatch }
            }
            if palette.custom != nil {
                Swatch(color: custom, selected: custom.near(color) && !palette.colors.contains { $0.near(color) }) { color = custom }
                ColorPicker("Custom", selection: Binding(get: { Color(nsColor: custom.ns) }, set: {
                    custom = RGBA(NSColor($0))
                    color = custom
                }))
                .labelsHidden()
            }
        }
    }
}

private struct Swatch: View {
    let color: RGBA
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().fill(Color(nsColor: color.visible ? color.ns : .white))
                Circle().strokeBorder(Color.secondary.opacity(0.5))
                if !color.visible {
                    Path { path in
                        path.move(to: CGPoint(x: 3, y: 13))
                        path.addLine(to: CGPoint(x: 13, y: 3))
                    }
                    .stroke(.red, lineWidth: 1.5)
                }
                if selected {
                    Circle().strokeBorder(Color.accentColor, lineWidth: 2).padding(-3)
                }
            }
            .frame(width: 16, height: 16)
        }
        .buttonStyle(.plain)
    }
}
