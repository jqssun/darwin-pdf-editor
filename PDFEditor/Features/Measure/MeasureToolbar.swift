import SwiftUI

struct MeasureToolbar: View {
    @ObservedObject var editor: DocumentEditor
    @ObservedObject var session: MeasureSession
    @State private var showsSettings = false

    var body: some View {
        ForEach(MeasureTool.allCases) { tool in
            ToolButton(tool.title, symbol: tool.symbol, selected: session.tool == tool) { session.toggle(tool) }
        }
        HStack {
            Divider()
            LabeledContent("Scale") {
                Text(verbatim: session.format.scaleText).monospacedDigit()
            }
        }
        LabeledContent("Length Unit") {
            Button(session.format.unit.title) { showsSettings.toggle() }
                .popover(isPresented: $showsSettings) { MeasureSettings(session: session) }
        }
    }
}

struct MeasureOptions: View {
    @ObservedObject var editor: DocumentEditor
    @ObservedObject var session: MeasureSession

    var body: some View {
        if let tool = editor.tool as? PolyTool {
            VertexBanner(editor: editor, tool: tool)
        } else if let tool = editor.tool as? CalibrateTool {
            CalibrateBanner(editor: editor, session: session, tool: tool)
        }
    }
}

struct MeasureMenu: View {
    let editor: DocumentEditor

    var body: some View {
        ForEach(MeasureTool.allCases) { tool in
            Button(tool.title) { editor.session(MeasureSession.self).select(tool) }
        }
    }
}

private struct CalibrateBanner: View {
    let editor: DocumentEditor
    @ObservedObject var session: MeasureSession
    @ObservedObject var tool: CalibrateTool

    var body: some View {
        HStack {
            switch tool.step {
            case .first:
                Text("Select the first point of the segment with a known distance or [enter the scale manually](link)")
                    .foregroundStyle(.secondary)
                    .environment(\.openURL, OpenURLAction { _ in
                        tool.manual(editor: editor)
                        return .handled
                    })
            case .second:
                Text("Select the second point of the segment").foregroundStyle(.secondary)
            case .length:
                LabeledContent("Distance") {
                    TextField("Distance", text: $tool.text)
                        .labelsHidden()
                        .frame(width: 120)
                        .onSubmit { tool.apply(editor: editor) }
                }
                Button("Apply") { tool.apply(editor: editor) }
                Button("Cancel") { tool.restart(editor: editor) }
            case .manual:
                LabeledContent("Scale") {
                    TextField("Scale", text: $tool.numerator).frame(width: 60).labelsHidden()
                    Text(verbatim: session.format.unit.isMetric ? ":" : "=")
                    TextField("Scale", text: $tool.denominator).frame(width: 80).labelsHidden()
                        .onSubmit { tool.applyManual() }
                }
                Button("Apply") { tool.applyManual() }
                Button("Cancel") { tool.restart(editor: editor) }
            case .done:
                Text("The scale is set: \(session.format.scaleText)").foregroundStyle(.secondary)
                Button("Reset") { tool.reset(editor: editor) }
                Button("Cancel") { editor.use(editor.pointer) }
            }
        }
    }
}

private struct MeasureSettings: View {
    @ObservedObject var session: MeasureSession

    var body: some View {
        Form {
            Section("Units") {
                Picker("Units", selection: _binding(\.unit)) {
                    ForEach(MeasureUnit.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            if !session.format.unit.isMetric {
                Section("Foot and inch format") {
                    Picker("Foot and inch format", selection: _binding(\.style)) {
                        Text("Decimal (e.g. \("16.5"))").tag(MeasureStyle.decimal)
                        Text("Fractional (e.g. \("16 1/2"))").tag(MeasureStyle.fractional)
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
                Section("Precision") {
                    Picker("Precision", selection: _binding(\.precision)) {
                        ForEach(MeasureFormat.precisions, id: \.self) { Text(verbatim: $0 == 1 ? "1" : "1/\($0)").tag($0) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 260)
    }

    private func _binding<Value>(_ path: WritableKeyPath<MeasureFormat, Value>) -> Binding<Value> {
        Binding(get: { session.format[keyPath: path] }, set: { value in
            var next = session.format
            next[keyPath: path] = value
            session.change(next, name: String(localized: "Measure Settings"))
        })
    }
}

extension MeasureUnit {
    var title: LocalizedStringKey {
        switch self {
        case .millimeters: "Millimeters"
        case .meters: "Meters"
        case .inches: "Inches"
        case .feet: "Feet"
        }
    }
}
