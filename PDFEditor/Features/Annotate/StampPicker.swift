import AppKit
import SwiftUI

struct StampPicker: View {
    private enum Tab {
        case standard, custom
    }

    @ObservedObject var editor: DocumentEditor
    @ObservedObject var settings: AnnotateSettings
    @ObservedObject var images: ImageStamps
    let done: () -> Void
    @State private var tab = Tab.standard
    @State private var text = ""
    @State private var date = false
    @State private var time = false
    @State private var preset = 1

    private let columns = [GridItem(.adaptive(minimum: 130), spacing: 8)]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Stamps", selection: $tab) {
                Text("Standard").tag(Tab.standard)
                Text("Custom").tag(Tab.custom)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Text Stamps").font(.headline)
                    _textGrid
                    if tab == .custom {
                        Text("Image Stamps").font(.headline)
                        _imageGrid
                    }
                }
            }
            .frame(height: tab == .custom ? 260 : 200)
            if tab == .custom {
                Divider()
                _creator
            }
        }
        .padding()
        .frame(width: 320)
    }

    private var _textGrid: some View {
        LazyVGrid(columns: columns, spacing: 8) {
            ForEach(tab == .standard ? StampStyle.standard : settings.customStamps, id: \.self) { stamp in
                Button { _pick(.text(stamp)) } label: {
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

    private var _imageGrid: some View {
        VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(images.stamps) { stamp in
                    Button { _pick(.image(stamp.id)) } label: {
                        Group {
                            if let image = images.image(stamp.id) {
                                Image(decorative: image, scale: 1).resizable().scaledToFit()
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 34, maxHeight: 60)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("Delete") { images.remove(stamp) }
                    }
                    .draggable(stamp.id)
                    .dropDestination(for: String.self) { ids, _ in
                        guard let source = ids.first.flatMap(images.stamp) else { return false }
                        images.move(source, to: stamp)
                        return true
                    }
                }
            }
            HStack {
                Button("Add Image…") {
                    if let picture = ImagePicker.image(message: String(localized: "Choose an image for a new stamp.")) {
                        images.add(picture)
                    }
                }
                Button("Paste") {
                    if let picture = NSImage(pasteboard: .general) {
                        images.add(picture)
                    }
                }
                .disabled(!NSImage.canInit(with: .general))
            }
        }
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
        Popover.show { close in StampPicker(editor: editor, settings: settings, images: .shared, done: close) }
    }

    private func _pick(_ stamp: StampChoice) {
        settings.stamp = stamp
        Annotate.select(.stamp, editor: editor, settings: settings)
        done()
    }
}
