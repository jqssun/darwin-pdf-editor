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
        if let tool = Annotate.active(in: editor) {
            if let kind = tool.params {
                StyleControls(kind: kind, params: Binding(get: { settings[kind] }, set: { settings[kind] = $0 }))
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
                    ForEach(BorderStyle.allCases, id: \.self) { Text($0.title).tag($0) }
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
            }
            if kind == .eraser {
                Slider(value: $params.radius, in: 2 ... 40) { Text("Eraser Size") }
                    .frame(width: 160)
            }
        }
        .menuStyle(.borderlessButton)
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
                Button(family) {
                    if let font = NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: size) {
                        name = font.fontName
                    }
                }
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
