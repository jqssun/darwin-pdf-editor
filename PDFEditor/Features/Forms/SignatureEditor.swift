#if os(macOS)
import AppKit
#endif
import SwiftUI
import UniformTypeIdentifiers

@MainActor
enum SignatureEditorPanel {
    static func run(editing: (any Signature)? = nil, on presenter: Presenter?, completion: @escaping (any Signature) -> Void) {
        Sheet.present(on: presenter) { close in
            SignatureEditor(editing: editing, presenter: presenter) { result in
                close()
                result.map(completion)
            }
        }
    }
}

enum SignatureFonts {
    static let names = ["SnellRoundhand", "BradleyHandITCTT-Bold", "SavoyeLetPlain", "Apple-Chancery", "Noteworthy-Light", "Zapfino"]
        .filter { PlatformFont(name: $0, size: 13) != nil }

    static func title(_ name: String) -> String {
        #if os(macOS)
        NSFont(name: name, size: 13)?.displayName ?? name
        #else
        CTFontCopyDisplayName(CTFontCreateWithName(name as CFString, 13, nil)) as String
        #endif
    }
}

@MainActor
final class InkDraft: ObservableObject {
    enum Input: Hashable {
        case keyboard, trackpad, draw
    }

    let canvas = InkCanvas()
    @Published var isEmpty = true
    @Published var input = Input.draw {
        didSet {
            #if os(macOS)
            canvas.setTrackpad(input == .trackpad)
            #endif
        }
    }

    init() {
        canvas.onChange = { [weak self] in
            guard let self else { return }
            isEmpty = canvas.isEmpty
        }
        #if os(macOS)
        canvas.onTrackpadEnd = { [weak self] in
            self?.input = .draw
        }
        #endif
    }
}

struct InkCanvasView: PlatformViewRepresentable {
    let draft: InkDraft

    #if os(macOS)
    func makeNSView(context: Context) -> InkCanvas {
        draft.canvas
    }

    func updateNSView(_ view: InkCanvas, context: Context) {}
    #else
    func makeUIView(context: Context) -> InkCanvas {
        draft.canvas
    }

    func updateUIView(_ view: InkCanvas, context: Context) {}
    #endif
}

struct SignatureEditor: View {
    let editing: (any Signature)?
    let presenter: Presenter?
    let finish: ((any Signature)?) -> Void
    @State private var name = ""
    @State private var font = SignatureFonts.names[0]
    @State private var color = RGBA.black
    @State private var image: CGImage?
    @StateObject private var draft = InkDraft()
    @State private var source = PopoverAnchor()

    var body: some View {
        Dialog(
            editing == nil ? String(localized: "Create new signature") : String(localized: "Edit Signature"),
            confirm: "Create",
            enabled: _result() != nil,
            alignment: .center,
            onCancel: { finish(nil) },
            onConfirm: { finish(_result()) }
        ) {
            Picker("Input", selection: $draft.input) {
                Text("Keyboard").tag(InkDraft.Input.keyboard)
                #if os(macOS)
                Text("Trackpad").tag(InkDraft.Input.trackpad)
                Text("Mouse").tag(InkDraft.Input.draw)
                #else
                Text("Draw").tag(InkDraft.Input.draw)
                #endif
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .disabled(image != nil)
            pad
                .sheetWidth(480)
                .frame(height: 180)
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(.separatorEdge))
                .onDrop(of: [.image, .fileURL], isTargeted: nil, perform: _drop)
            if image == nil, draft.input != .keyboard, draft.isEmpty {
                VStack(spacing: 4) {
                    Text("Drag and drop image to create a new signature\nor")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                    Button("Open Image", action: _openImage)
                        .popoverAnchor(source)
                }
            }
        } bar: { buttons in
            if image == nil {
                ColorWell(color: Binding(get: { color }, set: {
                    color = $0
                    draft.canvas.color = $0.platform
                }))
                .help("Color")
            }
            if draft.input == .keyboard, image == nil {
                MenuPicker("Font", selection: $font) {
                    ForEach(SignatureFonts.names, id: \.self) { name in
                        Text(SignatureFonts.title(name)).tag(name)
                    }
                }
                .frame(width: 200)
            }
            Spacer()
            Button("Clear", action: _clear)
            buttons.cancel
            buttons.confirm
        }
        .onAppear(perform: _load)
    }

    @ViewBuilder private var pad: some View {
        if let image {
            Image(decorative: image, scale: 1)
                .resizable()
                .scaledToFit()
                .padding(8)
        } else if draft.input == .keyboard {
            TextField("Type your name", text: $name)
                .textFieldStyle(.plain)
                .font(.custom(font, size: 36))
                .foregroundStyle(Color(cgColor: color.cg))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
        } else {
            ZStack(alignment: .bottom) {
                InkCanvasView(draft: draft)
                if draft.input == .trackpad {
                    Text("Press any key when finished")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(6)
                }
            }
        }
    }

    private func _result() -> (any Signature)? {
        let uid = editing?.uid ?? UUID().uuidString
        if let image {
            return ImageSignature(image: image, uid: uid)
        }
        if draft.input == .keyboard {
            let text = name.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : TextSignature(name: text, fontName: font, color: color.platform, uid: uid)
        }
        guard !draft.isEmpty, let ink = draft.canvas.signature() else { return nil }
        return InkSignature(paths: ink.paths, size: ink.size, color: ink.color, uid: uid)
    }

    private func _clear() {
        image = nil
        name = ""
        draft.canvas.clear()
    }

    private func _load() {
        switch editing {
        case let text as TextSignature:
            draft.input = .keyboard
            name = text.name
            font = text.fontName
            color = RGBA(text.color)
        case let picture as ImageSignature:
            image = picture.image
        case let ink as InkSignature:
            color = RGBA(ink.color)
        default:
            break
        }
        draft.canvas.color = color.platform
        if let ink = editing as? InkSignature { draft.canvas.load(ink) }
    }

    private func _openImage() {
        Task { image = await ImagePicker.image(on: presenter, from: source.view, rect: source.view?.bounds)?.bitmap }
    }

    private func _drop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
            guard let data, let picture = PlatformImage(data: data)?.bitmap else { return }
            DispatchQueue.main.async {
                image = picture
            }
        }
        return true
    }
}
