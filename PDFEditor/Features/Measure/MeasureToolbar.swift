import SwiftUI

struct MeasureToolbar: View {
    @ObservedObject var editor: DocumentEditor

    var body: some View {
        MeasureBar(editor: editor, session: .of(editor))
    }
}

private struct MeasureBar: View {
    @ObservedObject var editor: DocumentEditor
    @ObservedObject var session: MeasureSession
    @State private var showsSettings = false

    var body: some View {
        HStack(spacing: 12) {
            _tool(session.calibrate, "Calibrate", image: "scope", help: "Calibrate")
            _tool(session.distance, "Distance", image: "ruler", help: "Distance Tool")
            _tool(session.area, "Area", image: "square.dashed", help: "Area Tool")
            _tool(session.perimeter, "Perimeter", image: "pentagon", help: "Perimeter Tool")
            Divider().frame(height: 16)
            Text("Scale:").foregroundStyle(.secondary)
            Text(verbatim: session.format.scaleText).monospacedDigit()
            Text("Length unit:").foregroundStyle(.secondary)
            Button(session.format.unit.title) { showsSettings.toggle() }
                .popover(isPresented: $showsSettings) { MeasureSettings(session: session) }
            Spacer()
            if let tool = editor.tool as? PolyTool {
                PolyBanner(editor: editor, tool: tool)
            } else if let tool = editor.tool as? CalibrateTool {
                CalibrateBanner(editor: editor, session: session, tool: tool)
            }
        }
    }

    private func _tool(_ tool: PageTool, _ title: LocalizedStringKey, image: String, help: LocalizedStringKey) -> some View {
        Toggle(isOn: Binding(get: { editor.tool === tool }, set: { editor.use($0 ? tool : editor.pointer) })) {
            Label(title, systemImage: image)
        }
        .toggleStyle(.button)
        .help(help)
    }
}

private struct PolyBanner: View {
    let editor: DocumentEditor
    @ObservedObject var tool: PolyTool

    var body: some View {
        Text(hint).foregroundStyle(.secondary)
        Button("Undo") { editor.undoManager.undo() }
            .disabled(tool.placed == 0)
        Button("Complete") { tool.complete(editor: editor) }
            .disabled(!tool.canComplete)
    }

    private var hint: LocalizedStringKey {
        switch (tool.kind, tool.placed) {
        case (.perimeter, 0): "Click the starting point of the path."
        case (.perimeter, 1): "Click the next point."
        case (.perimeter, _): "Click Complete to finish the path."
        case (.area, 0): "Click on any vertex of the shape you are measuring."
        case (.area, 1 ... 2): "Click the next vertex."
        case (.area, _): "Click Complete to calculate the area."
        }
    }
}

private struct CalibrateBanner: View {
    let editor: DocumentEditor
    @ObservedObject var session: MeasureSession
    @ObservedObject var tool: CalibrateTool

    var body: some View {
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
            TextField("Distance", text: $tool.text)
                .frame(width: 120)
                .onSubmit { tool.apply(editor: editor) }
            Button("Apply") { tool.apply(editor: editor) }
            Button("Cancel") { tool.restart(editor: editor) }
        case .manual:
            TextField("Scale", text: $tool.numerator).frame(width: 60).labelsHidden()
            Text(verbatim: session.format.unit.isMetric ? ":" : "=")
            TextField("Scale", text: $tool.denominator).frame(width: 80).labelsHidden()
                .onSubmit { tool.applyManual() }
            Button("Apply") { tool.applyManual() }
            Button("Cancel") { tool.restart(editor: editor) }
        case .done:
            Text("The scale is set: \(session.format.scaleText)").foregroundStyle(.secondary)
            Button("Reset") { tool.reset(editor: editor) }
            Button("Cancel") { editor.use(editor.pointer) }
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
