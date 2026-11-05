import SwiftUI
import UniformTypeIdentifiers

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
                    Image(platformImage: stamp.image(height: 26))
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
                    .reorders(stamp, in: images)
                }
            }
            HStack {
                Button("Add Image…") {
                    Task {
                        if let picture = await ImagePicker.image(message: String(localized: "Choose an image for a new stamp.")) {
                            images.add(picture)
                        }
                    }
                }
                Button("Paste") {
                    if let picture = Clipboard.general.image {
                        images.add(picture)
                    }
                }
                .disabled(!Clipboard.general.hasImage)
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
            #if os(iOS)
                .textFieldStyle(.roundedBorder)
            #endif
            #if os(macOS)
            HStack {
                _dateToggle
                _timeToggle
                Spacer()
                _presets
            }
            #else
            _dateToggle
            _timeToggle
            _presets
            #endif
            Image(platformImage: _draft.image(height: 30))
                .frame(maxWidth: .infinity)
            Button("Create") {
                settings.customStamps.append(_draft)
                text = ""
            }
            .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    private var _dateToggle: some View {
        Toggle("Date", isOn: $date)
    }

    private var _timeToggle: some View {
        Toggle("Time", isOn: $time)
    }

    private var _presets: some View {
        Picker("Style", selection: $preset) {
            ForEach(StampStyle.presets.indices, id: \.self) { index in
                Image(platformImage: StampStyle.custom("A", preset: StampStyle.presets[index], date: false, time: false)
                    .image(height: 18)).tag(index)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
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

private extension View {
    @ViewBuilder func reorders(_ stamp: ImageStamp, in images: ImageStamps) -> some View {
        if #available(iOS 16, *) {
            draggable(stamp.id).dropDestination(for: String.self) { ids, _ in
                guard let source = ids.first.flatMap(images.stamp) else { return false }
                images.move(source, to: stamp)
                return true
            }
        } else {
            onDrag { NSItemProvider(object: stamp.id as NSString) }.onDrop(of: [.utf8PlainText], isTargeted: nil) { providers in
                providers.first?.loadObject(ofClass: NSString.self) { id, _ in
                    guard let id = id as? String else { return }
                    Task { @MainActor in images.stamp(id).map { images.move($0, to: stamp) } }
                }
                return true
            }
        }
    }
}
