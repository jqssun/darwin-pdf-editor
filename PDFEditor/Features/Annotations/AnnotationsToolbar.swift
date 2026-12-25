import SwiftUI

struct AnnotationsToolbar: View {
    @ObservedObject var editor: DocumentEditor
    @ObservedObject private var settings = AnnotationsSettings.shared

    var body: some View {
        ForEach(AnnotationsGroup.allCases.flatMap(\.tools), id: \.self) { _button($0) }
    }

    @ViewBuilder private func _button(_ tool: AnnotationsTool) -> some View {
        switch tool {
        case .underline:
            _toggle(tool, symbol: settings.squiggly ? "scribble" : tool.symbol)
        case .text:
            _toggle(tool, symbol: settings.typewriter && settings.insertsDate ? "calendar" : tool.symbol)
        case .shapes:
            _toggle(tool, symbol: settings.shape.symbol)
        default:
            _toggle(tool, symbol: tool.symbol)
        }
    }

    private func _active(_ tool: AnnotationsTool) -> Bool {
        Annotations.active(in: editor)?.button == tool
    }

    private func _toggle(_ tool: AnnotationsTool, symbol: String) -> some View {
        ToolButton(tool.title, symbol: symbol, selected: _active(tool)) { Annotations.toggle(tool, editor: editor, settings: settings) }
    }
}

struct AnnotationsOptions: View {
    @ObservedObject var editor: DocumentEditor
    let revision: Int
    @ObservedObject private var settings = AnnotationsSettings.shared

    var body: some View {
        switch AnnotationsPane(editor) {
        case let .stamps(pick):
            StampPicker(editor: editor, settings: settings, images: .shared, pick: pick)
        case let pane:
            Section { _controls(pane) }
        }
    }

    @ViewBuilder private func _controls(_ pane: AnnotationsPane?) -> some View {
        switch pane {
        case let .crop(crop):
            CropControls(crop: crop.crop, editor: editor)
        case let .link(link):
            LinkControls(tool: link, editor: editor)
        case let .tool(tool, kind):
            if tool.button == .shapes {
                MenuPicker(
                    "Shape",
                    selection: Binding(get: { settings.shape }, set: { Annotations.select($0, editor: editor, settings: settings) })
                ) {
                    ForEach(ShapeKind.plain.filter(\.isOffered), id: \.self, content: _shape)
                    let stamps = ShapeKind.stamps.filter(\.isOffered)
                    if !stamps.isEmpty {
                        Section(ShapeKind.stampsTitle) { ForEach(stamps, id: \.self, content: _shape) }
                    }
                }
            }
            if let box = tool as? TextBoxTool {
                IntentPicker(kind: Binding(get: { box.kind }, set: {
                    settings.typewriter = $0 == .typewriter
                    Annotations.select(.text, editor: editor, settings: settings)
                }))
                TextBoxControls(tool: box, settings: box.settings, editor: editor)
            } else {
                StyleControls(kind: kind, params: Binding(get: { settings[kind] }, set: { settings[kind] = $0 }))
            }
            _extras(tool, kind: kind)
        case let .typing(box):
            TextBoxControls(tool: box, settings: box.settings, editor: editor)
        case let .annotation(annotation, kind, tool):
            if kind.isFreeText {
                IntentPicker(kind: Binding(get: { annotation.intent == "FreeTextCallout" ? nil : kind }, set: { next in
                    guard let next else { return }
                    Properties.change(annotation, editor: editor) {
                        $0.intent = next.intent
                        $0["CL"] = nil
                        $0["LE"] = nil
                    }
                }))
            }
            StyleControls(kind: kind, params: Binding(
                get: { ToolParams(annotation, kind: kind, base: settings[kind]) },
                set: { next in
                    Properties.change(annotation, editor: editor) { next.apply(to: $0, kind: kind) }
                    if tool != nil { settings[kind] = next }
                }
            ))
            if let tool {
                _extras(tool, kind: kind)
            }
        case .stamps?, nil:
            EmptyView()
        }
    }

    @ViewBuilder private func _extras(_ tool: AnnotatingTool, kind: ToolKind) -> some View {
        if (tool as? TextBoxTool)?.kind == .typewriter {
            _dates
        }
        if kind == .pen {
            Toggle("Variable Width", isOn: Binding(get: { settings[.pen].variable }, set: { settings[.pen].variable = $0 }))
                .help("Vary Line Width with Pressure")
        }
        if tool.button == .underline {
            Toggle("Squiggly", isOn: Binding(get: { settings.squiggly }, set: {
                settings.squiggly = $0
                Annotations.select(.underline, editor: editor, settings: settings)
            }))
        }
        if let polygon = tool as? PolygonTool {
            VertexBanner(editor: editor, tool: polygon)
        }
    }

    private func _shape(_ shape: ShapeKind) -> some View {
        Label(shape.title, systemImage: shape.symbol).tag(shape)
    }

    @ViewBuilder private var _dates: some View {
        Toggle("Insert Date", isOn: $settings.insertsDate)
        MenuPicker("Date Format", selection: $settings.dateFormat) {
            ForEach(DatePresets.formats().including(settings.dateFormat), id: \.self) { format in
                Text(DatePresets.string(Date(), format: format)).tag(format)
            }
        }
        .disabled(!settings.insertsDate)
    }
}

@MainActor
enum AnnotationsPane {
    case crop(CropTool)
    case link(LinkTool)
    case stamps(StampPick)
    case tool(AnnotatingTool, ToolKind)
    case typing(TextBoxTool)
    case annotation(Annot, ToolKind, AnnotatingTool?)

    init?(_ editor: DocumentEditor) {
        let active = Annotations.active(in: editor)
        if let crop = editor.tool as? CropTool {
            self = .crop(crop)
        } else if let link = editor.tool as? LinkTool {
            self = .link(link)
        } else if let pick = StampPick(editor.tool) {
            self = .stamps(pick)
        } else if let box = editor.pointer.typing {
            self = .typing(box)
        } else if (active as? InlineTool)?.field == nil, let annotation = editor.pointer.selected, annotation.page != nil,
                  let kind = ToolKind(annotation)
        {
            self = .annotation(annotation, kind, active?.params == kind ? active : nil)
        } else if let tool = active {
            guard let kind = tool.params else { return nil }
            self = .tool(tool, kind)
        } else {
            return nil
        }
    }

    var title: String {
        switch self {
        case .crop: String(localized: "Crop")
        case .link: AnnotationsTool.link.title
        case .stamps: AnnotationsTool.stamp.title
        case let .typing(box): box.kind.name
        case let .tool(_, kind), let .annotation(_, kind, _): kind.name
        }
    }
}

private struct IntentPicker: View {
    @Binding var kind: ToolKind?

    var body: some View {
        SegmentedPicker("Type", selection: $kind) {
            Text("Text Box").tag(ToolKind?.some(.text))
            Text("Typewriter").tag(ToolKind?.some(.typewriter))
            if kind == nil {
                Text("Callout").tag(ToolKind?.none)
            }
        }
    }
}

private struct TextBoxControls: View {
    @ObservedObject var tool: TextBoxTool
    @ObservedObject var settings: AnnotationsSettings
    let editor: DocumentEditor

    var body: some View {
        StyleControls(kind: tool.kind, params: Binding(get: { tool.format }, set: { tool.format($0, editor: editor) }))
    }
}

struct StyleControls: View {
    let kind: ToolKind
    @Binding var params: ToolParams

    var body: some View {
        if kind.hasColor, !kind.isFreeText {
            LabeledContent(kind.isShape ? "Border Color" : "Color") {
                ColorWell(color: $params.color)
            }
        }
        if kind.hasFill {
            LabeledContent(kind.isFreeText ? "Background Color" : "Fill Color") {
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
            NumberField("Line Width", value: $params.width, in: 0 ... 100, digits: 2, unit: String(localized: "pt"))
        }
        if kind.hasBorder {
            MenuPicker("Border Style", selection: $params.border) {
                ForEach(kind.borders, id: \.self) { Text($0.title).tag($0) }
            }
        }
        if kind.hasOpacity {
            NumberField(
                "Opacity",
                value: Binding(get: { params.opacity * 100 }, set: { params.opacity = $0 / 100 }),
                in: 1 ... 100,
                unit: String(localized: "%")
            )
        }
        if kind.hasBlend {
            MenuPicker("Blend Mode", selection: $params.blend) {
                ForEach(BlendMode.offered.including(params.blend), id: \.self) {
                    Text($0.title).tag($0)
                }
            }
        }
        if kind.isFreeText {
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
            NumberField("Eraser Size", value: $params.size, in: 4 ... 80, unit: String(localized: "pt"))
            Toggle("Magic Eraser", isOn: $params.magic)
                .help("Erase Whole Strokes on Touch")
        }
    }
}

private struct HatchControls: View {
    @Binding var hatch: Hatch?
    @ObservedObject private var settings = AnnotationsSettings.shared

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
