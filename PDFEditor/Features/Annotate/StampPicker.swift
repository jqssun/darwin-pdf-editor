import AppKit
import SwiftUI

struct StampPicker: View {
    private enum Tab {
        case standard, custom
    }

    @ObservedObject var editor: DocumentEditor
    @ObservedObject var settings: AnnotateSettings
    let done: () -> Void
    @State private var tab = Tab.standard
    @State private var text = ""
    @State private var date = false
    @State private var time = false
    @State private var preset = 1

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Stamps", selection: $tab) {
                Text("Standard").tag(Tab.standard)
                Text("Custom").tag(Tab.custom)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            Text("Text Stamps").font(.headline)
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 8)], spacing: 8) {
                    ForEach(tab == .standard ? StampStyle.standard : settings.customStamps, id: \.self) { stamp in
                        Button { _pick(stamp) } label: {
                            Image(nsImage: stamp.image(height: 26))
                                .frame(maxWidth: .infinity, minHeight: 34)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            if tab == .custom {
                                Button("Delete") { settings.customStamps.removeAll { $0 == stamp } }
                            }
                        }
                    }
                }
            }
            .frame(height: 200)
            if tab == .custom {
                Divider()
                _creator
            }
        }
        .padding()
        .frame(width: 320)
    }

    private var _draft: StampStyle {
        StampStyle.custom(text.isEmpty ? String(localized: "Stamp") : text, preset: StampStyle.presets[preset], date: date, time: time)
    }

    private var _creator: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Create new stamp").font(.headline)
            TextField("Stamp Text", text: $text)
            HStack {
                Toggle("Date", isOn: $date)
                Toggle("Time", isOn: $time)
                Spacer()
                Picker("Style", selection: $preset) {
                    ForEach(StampStyle.presets.indices, id: \.self) { index in
                        Image(nsImage: StampStyle.custom("A", preset: StampStyle.presets[index], date: false, time: false)
                            .image(height: 18)).tag(index)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            Image(nsImage: _draft.image(height: 30))
                .frame(maxWidth: .infinity)
            Button("Create") {
                settings.customStamps.append(_draft)
                text = ""
            }
            .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    static func present(editor: DocumentEditor, settings: AnnotateSettings = .shared) {
        Popover.show { close in StampPicker(editor: editor, settings: settings, done: close) }
    }

    private func _pick(_ stamp: StampStyle) {
        settings.stamp = stamp
        Annotate.select(.stamp, editor: editor, settings: settings)
        done()
    }
}
