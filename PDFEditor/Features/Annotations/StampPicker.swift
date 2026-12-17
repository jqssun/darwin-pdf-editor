import SwiftUI
import UniformTypeIdentifiers

struct StampPicker: View {
    private enum Tab: String {
        case standard, marks, signatures, custom
    }

    @ObservedObject var editor: DocumentEditor
    @ObservedObject var settings: AnnotationsSettings
    @ObservedObject var images: ImageStamps
    let pick: StampPick
    @AppStorage("PDFEditor.annotations.stampTab") private var tab = Tab.standard
    @State private var text = ""
    @State private var date = false
    @State private var time = false
    @State private var preset = 1
    @State private var source = PopoverAnchor()

    private let columns = [GridItem(.adaptive(minimum: 130), spacing: 8)]

    var body: some View {
        Section {
            MenuPicker("Library", selection: $tab) {
                Text("Standard").tag(Tab.standard)
                Text("Marks").tag(Tab.marks)
                Text("Signatures").tag(Tab.signatures)
                Text("Custom").tag(Tab.custom)
            }
        }
        switch tab {
        case .standard:
            Section { _textGrid(StampStyle.standard) } header: { Text("Text Stamps") }
        case .marks:
            Section { _marks } footer: { _hints(MarkTool.hints) }
        case .signatures:
            Section {
                SignatureList(store: .shared, presenter: editor.presenter, selected: _signature, pick: _sign)
            } footer: {
                _hints(SignatureTool.hints)
            }
        case .custom:
            if !settings.customStamps.isEmpty {
                Section { _textGrid(settings.customStamps) } header: { Text("Text Stamps") }
            }
            Section { _imageGrid } header: { Text("Image Stamps") }
            Section { _creator } header: { Text("Create new stamp") }
        }
    }

    private func _textGrid(_ stamps: [StampStyle]) -> some View {
        LazyVGrid(columns: columns, spacing: 8) {
            ForEach(stamps, id: \.self) { stamp in
                Button { _choose(.stamp(.text(stamp))) } label: {
                    _image(stamp, height: 26)
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .picked(pick == .stamp(.text(stamp)))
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

    private var _marks: some View {
        LazyVGrid(columns: columns, spacing: 8) {
            ForEach(Mark.allCases, id: \.self) { mark in
                Button { _choose(.mark(mark)) } label: {
                    Image(platformImage: .drawn(CGSize(width: 26, height: 26)) { mark.draw(in: $1, context: $0) })
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 6))
                        .picked(pick == .mark(mark))
                }
                .buttonStyle(.plain)
                .help(mark.title)
                .accessibilityLabel(mark.title)
            }
        }
    }

    private func _image(_ stamp: StampStyle, height: CGFloat) -> some View {
        Image(platformImage: stamp.image(height: height))
            .resizable()
            .scaledToFit()
            .frame(height: height)
            .accessibilityLabel(Text(verbatim: stamp.text))
    }

    private func _hints(_ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(lines, id: \.self) { Text($0) }
        }
    }

    @ViewBuilder private var _imageGrid: some View {
        if !images.stamps.isEmpty {
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(images.stamps) { stamp in
                    Button { _choose(.stamp(.image(stamp.id))) } label: {
                        Group {
                            if let image = images.image(stamp.id) {
                                Image(decorative: image, scale: 1).resizable().scaledToFit()
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 34, maxHeight: 60)
                        .picked(pick == .stamp(.image(stamp.id)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Image Stamp")
                    .contextMenu {
                        Button("Delete") { images.remove(stamp) }
                    }
                    .reorders(stamp, in: images)
                }
            }
        }
        HStack {
            Button("Add Image…") {
                Task {
                    let message = String(localized: "Choose an image for a new stamp.")
                    let view = source.view
                    if let picture = await ImagePicker.image(message: message, on: editor.presenter, from: view, rect: view?.bounds) {
                        _add(picture)
                    }
                }
            }
            .popoverAnchor(source)
            Button("Paste") {
                if let picture = Clipboard.general.image {
                    _add(picture)
                }
            }
            .disabled(!Clipboard.general.hasImage)
        }
        .buttonStyle(.borderless)
    }

    private var _draft: StampStyle {
        StampStyle.custom(text.isEmpty ? String(localized: "Stamp") : text, preset: StampStyle.presets[preset], date: date, time: time)
    }

    @ViewBuilder private var _creator: some View {
        TextField("Stamp Text", text: $text)
        Toggle("Date", isOn: $date)
        Toggle("Time", isOn: $time)
        SegmentedPicker("Style", selection: $preset) {
            ForEach(StampStyle.presets.indices, id: \.self) { index in
                Image(platformImage: StampStyle.custom("A", preset: StampStyle.presets[index], date: false, time: false)
                    .image(height: 18)).tag(index)
            }
        }
        _image(_draft, height: 30)
            .frame(maxWidth: .infinity)
        Button("Create") {
            let made = _draft
            settings.customStamps.append(made)
            text = ""
            _choose(.stamp(.text(made)))
        }
        .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    private var _signature: String? {
        guard case let .signature(uid) = pick else { return nil }
        return uid
    }

    private func _choose(_ next: StampPick) {
        Annotations.select(next, editor: editor, settings: settings)
    }

    private func _sign(_ signature: any Signature) {
        guard SignatureStore.shared.mine.contains(where: { $0.uid == signature.uid }) else {
            return editor.use(SignatureTool(signature), in: .annotations)
        }
        _choose(.signature(signature.uid))
    }

    private func _add(_ picture: PlatformImage) {
        if let stamp = images.add(picture) { _choose(.stamp(.image(stamp.id))) }
    }
}

private extension View {
    func reorders(_ stamp: ImageStamp, in images: ImageStamps) -> some View {
        onDrag { NSItemProvider(object: stamp.id as NSString) }.onDrop(of: [.utf8PlainText], isTargeted: nil) { providers in
            providers.first?.loadObject(ofClass: NSString.self) { id, _ in
                guard let id = id as? String else { return }
                Task { @MainActor in images.stamp(id).map { images.move($0, to: stamp) } }
            }
            return true
        }
    }
}
