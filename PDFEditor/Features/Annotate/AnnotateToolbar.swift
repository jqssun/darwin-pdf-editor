import PDFKit
import SwiftUI

struct AnnotateToolbar: View {
    @ObservedObject var editor: DocumentEditor
    @ObservedObject private var settings = AnnotateSettings.shared
    @State private var selection = 0

    var body: some View {
        HStack(spacing: 12) {
            ForEach(Array(AnnotateGroup.allCases.enumerated()), id: \.offset) { index, group in
                if index > 0 {
                    Divider().frame(height: 20)
                }
                HStack(spacing: 2) {
                    ForEach(group.tools, id: \.self) { _button($0) }
                }
            }
            Divider().frame(height: 20)
            _properties
            Spacer(minLength: 0)
            if let tool = editor.tool as? PolygonTool {
                VertexBanner(editor: editor, tool: tool)
            }
        }
        .onReceive(editor.pageChanged) { _ in selection &+= 1 }
    }

    @ViewBuilder private func _button(_ tool: AnnotateTool) -> some View {
        let active = Annotate.active(in: editor)?.button == tool
        Group {
            switch tool {
            case .underline:
                Menu {
                    ForEach(UnderlineStyle.allCases, id: \.self) { style in
                        Button(style.title) { Annotate.select(style, editor: editor, settings: settings) }
                    }
                } label: {
                    Label(tool.title, systemImage: settings.underline == .squiggly ? "scribble" : tool.symbol)
                } primaryAction: {
                    Annotate.toggle(tool, editor: editor, settings: settings)
                }
            case .shapes:
                Menu {
                    ForEach(ShapeKind.allCases, id: \.self) { shape in
                        Button { Annotate.select(shape, editor: editor, settings: settings) } label: { Label(
                            shape.title,
                            systemImage: shape.symbol
                        ) }
                    }
                } label: {
                    Label(tool.title, systemImage: settings.shape.symbol)
                } primaryAction: {
                    Annotate.toggle(tool, editor: editor, settings: settings)
                }
            case .stamp:
                Button { StampPicker.present(editor: editor, settings: settings) } label: { Label(tool.title, systemImage: tool.symbol) }
            case .signature:
                SignatureButton(editor: editor)
            default:
                Button { Annotate.toggle(tool, editor: editor, settings: settings) } label: { Label(tool.title, systemImage: tool.symbol) }
            }
        }
        .labelStyle(.iconOnly)
        .menuStyle(.borderlessButton)
        .buttonStyle(.borderless)
        .fixedSize()
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 6).fill(active ? Color.accentColor.opacity(0.25) : .clear))
        .help(tool.help)
    }

    @ViewBuilder private var _properties: some View {
        let _ = selection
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
        HStack(spacing: 10) {
            if let palette = kind.palette {
                PaletteView(palette: palette, color: $params.color, custom: $params.custom)
                    .help(kind == .text ? "Text Color" : "Color")
            }
            if let fill = kind.fillPalette {
                PaletteView(palette: fill, color: $params.fill, custom: $params.fillCustom)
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
                FontControls(name: $params.font, size: $params.fontSize)
                TextFormatControls(params: $params)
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
        Button {
            guard let next = hatch?.rotated else { return }
            hatch = next
            settings.hatches = settings.hatches.map { $0.type == next.type ? next : $0 }
        } label: {
            Label("Rotate Hatch Pattern", systemImage: "rotate.left")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .disabled(hatch?.type.rotates != true)
        .help("Rotate Hatch Pattern")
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
                }), supportsOpacity: false)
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

private struct FontControls: View {
    @Binding var name: String
    @Binding var size: Double

    var body: some View {
        Menu {
            ForEach(NSFontManager.shared.availableFontFamilies, id: \.self) { family in
                Button(family) { name = family }
            }
        } label: {
            Text(NSFont(name: name, size: size)?.familyName ?? name)
        }
        .fixedSize()
        .help("Font")
        TextField("Size", value: $size, format: .number)
            .frame(width: 36)
            .help("Font Size")
        Stepper("Font Size", value: $size, in: 4 ... 144)
            .labelsHidden()
    }
}

private struct TextFormatControls: View {
    @Binding var params: ToolParams

    var body: some View {
        HStack(spacing: 2) {
            Toggle(isOn: $params.bold) { Label("Bold", systemImage: "bold") }
                .help("Bold")
            Toggle(isOn: $params.italic) { Label("Italic", systemImage: "italic") }
                .help("Italic")
            Toggle(isOn: $params.underline) { Label("Underline", systemImage: "underline") }
                .help("Underline")
            Toggle(isOn: $params.strike) { Label("Strikethrough", systemImage: "strikethrough") }
                .help("Strikethrough")
        }
        .toggleStyle(.button)
        .labelStyle(.iconOnly)
        Picker("Alignment", selection: $params.alignment) {
            ForEach(TextAlign.allCases, id: \.self) { align in
                Label(align.title, systemImage: align.symbol).tag(align)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .labelStyle(.iconOnly)
        .fixedSize()
        .help("Alignment")
    }
}
