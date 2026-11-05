#if os(macOS)
import AppKit
#endif
import SwiftUI
import UniformTypeIdentifiers

@MainActor
enum SignatureEditorPanel {
    static func run(editing: (any Signature)? = nil, completion: @escaping (any Signature) -> Void) {
        var sheet: SheetHandle?
        let view = SignatureEditor(editing: editing) { result in
            sheet?.close()
            result.map(completion)
        }
        #if os(macOS)
        sheet = Sheet.show(view, on: NSApp.mainWindow)
        #else
        sheet = Sheet.show(view)
        #endif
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
    let canvas = InkCanvas()
    @Published var isEmpty = true
    #if os(macOS)
    @Published var tracking = false
    #endif

    init() {
        canvas.onChange = { [weak self] in
            guard let self else { return }
            isEmpty = canvas.isEmpty
        }
        #if os(macOS)
        canvas.onTrackpadEnd = { [weak self] in
            self?.tracking = false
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
    enum Input: Hashable {
        case keyboard, trackpad, draw
    }

    let editing: (any Signature)?
    let finish: ((any Signature)?) -> Void
    @State private var input = Input.draw
    @State private var name = ""
    @State private var font = SignatureFonts.names[0]
    @State private var color = RGBA.black
    @State private var image: CGImage?
    @StateObject private var draft = InkDraft()

    var body: some View {
        VStack(spacing: 12) {
            Text(editing == nil ? "Create new signature" : "Edit Signature")
                .font(.headline)
            Picker("Input", selection: $input) {
                Text("Keyboard").tag(Input.keyboard)
                #if os(macOS)
                Text("Trackpad").tag(Input.trackpad)
                Text("Mouse").tag(Input.draw)
                #else
                Text("Draw").tag(Input.draw)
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
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Self._edge))
                .onDrop(of: [.image, .fileURL], isTargeted: nil, perform: _drop)
            if image == nil, input != .keyboard, draft.isEmpty {
                VStack(spacing: 4) {
                    Text("Drag and drop image to create a new signature\nor")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                    Button("Open Image", action: _openImage)
                }
            }
            HStack {
                if image == nil {
                    ColorWell(color: Binding(get: { color }, set: {
                        color = $0
                        draft.canvas.color = $0.ns
                    }))
                    .help("Color")
                }
                if input == .keyboard, image == nil {
                    MenuPicker("Font", selection: $font) {
                        ForEach(SignatureFonts.names, id: \.self) { name in
                            Text(SignatureFonts.title(name)).tag(name)
                        }
                    }
                    .frame(width: 200)
                }
                Spacer()
                Button("Clear", action: _clear)
                Button("Cancel") { finish(nil) }
                    .keyboardShortcut(.cancelAction)
                Button("Create") { finish(_result()) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(_result() == nil)
            }
        }
        .padding(20)
        .onAppear(perform: _load)
        #if os(macOS)
            .onChange(of: input) { next in
                draft.tracking = next == .trackpad
            }
            .onChange(of: draft.tracking) { on in
                draft.canvas.setTrackpad(on)
                if !on, input == .trackpad {
                    input = .draw
                }
            }
        #endif
    }

    private static var _edge: some ShapeStyle {
        #if os(macOS)
        .separator
        #else
        Color.separator
        #endif
    }

    @ViewBuilder private var pad: some View {
        if let image {
            Image(decorative: image, scale: 1)
                .resizable()
                .scaledToFit()
                .padding(8)
        } else if input == .keyboard {
            TextField("Type your name", text: $name)
                .textFieldStyle(.plain)
                .font(.custom(font, size: 36))
                .foregroundStyle(Color(cgColor: color.cg))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
        } else {
            ZStack(alignment: .bottom) {
                InkCanvasView(draft: draft)
                if input == .trackpad {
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
        if input == .keyboard {
            let text = name.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : TextSignature(name: text, fontName: font, color: color.ns, uid: uid)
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
            input = .keyboard
            name = text.name
            font = text.fontName
            color = RGBA(text.color)
        case let picture as ImageSignature:
            image = picture.image
        case let ink as InkSignature:
            DispatchQueue.main.async {
                draft.canvas.load(ink)
            }
            color = RGBA(ink.color)
        default:
            break
        }
        draft.canvas.color = color.ns
    }

    private func _openImage() {
        Task { image = await ImagePicker.image()?.bitmap }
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
