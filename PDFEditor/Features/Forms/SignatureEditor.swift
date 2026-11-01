import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
enum SignatureEditorPanel {
    static func run(
        in window: NSWindow?,
        type: SignatureType,
        editing: (any Signature)? = nil,
        completion: @escaping (any Signature) -> Void
    ) {
        var sheet: NSWindow?
        sheet = Sheet.show(SignatureEditor(type: type, editing: editing) { result in
            sheet.map(Sheet.close)
            result.map(completion)
        }, on: window)
    }
}

enum SignatureFonts {
    static let names = ["SnellRoundhand", "BradleyHandITCTT-Bold", "SavoyeLetPlain", "Apple-Chancery", "Noteworthy-Light", "Zapfino"]
}

@MainActor
final class InkDraft: ObservableObject {
    let canvas = InkCanvas()
    @Published var isEmpty = true
    @Published var tracking = false

    init() {
        canvas.onChange = { [weak self] in
            guard let self else { return }
            isEmpty = canvas.isEmpty
        }
        canvas.onTrackpadEnd = { [weak self] in
            self?.tracking = false
        }
    }
}

struct InkCanvasView: NSViewRepresentable {
    let draft: InkDraft

    func makeNSView(context: Context) -> InkCanvas {
        draft.canvas
    }

    func updateNSView(_ view: InkCanvas, context: Context) {}
}

struct SignatureEditor: View {
    enum Input: Hashable {
        case keyboard, trackpad, mouse
    }

    let type: SignatureType
    let editing: (any Signature)?
    let finish: ((any Signature)?) -> Void
    @State private var input = Input.mouse
    @State private var name = ""
    @State private var font = SignatureFonts.names[0]
    @State private var color = SignatureDefaults.palette.count - 1
    @State private var image: CGImage?
    @StateObject private var draft = InkDraft()

    var body: some View {
        VStack(spacing: 12) {
            Text(editing == nil ? "Create new signature" : "Edit Signature")
                .font(.headline)
            Picker("Input", selection: $input) {
                Text("Keyboard").tag(Input.keyboard)
                Text("Trackpad").tag(Input.trackpad)
                Text("Mouse").tag(Input.mouse)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .disabled(image != nil)
            pad
                .frame(width: 480, height: 180)
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(.separator))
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
                    ForEach(SignatureDefaults.palette.indices, id: \.self) { index in
                        Button {
                            color = index
                            draft.canvas.color = SignatureDefaults.palette[index]
                        } label: {
                            Circle()
                                .fill(Color(nsColor: SignatureDefaults.palette[index]))
                                .frame(width: 18, height: 18)
                                .overlay(Circle().stroke(Color.accentColor, lineWidth: color == index ? 2 : 0).padding(-3))
                        }
                        .buttonStyle(.plain)
                    }
                }
                if input == .keyboard, image == nil {
                    Picker("Font", selection: $font) {
                        ForEach(SignatureFonts.names, id: \.self) { name in
                            Text(NSFont(name: name, size: 13)?.displayName ?? name).tag(name)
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
        .onChange(of: input) { _, next in
            draft.tracking = next == .trackpad
        }
        .onChange(of: draft.tracking) { _, on in
            draft.canvas.setTrackpad(on)
            if !on, input == .trackpad {
                input = .mouse
            }
        }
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
                .foregroundStyle(Color(nsColor: SignatureDefaults.palette[color]))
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
            return text.isEmpty ? nil : TextSignature(name: text, fontName: font, color: SignatureDefaults.palette[color], uid: uid)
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
            color = SignatureDefaults.palette.firstIndex(of: text.color) ?? color
        case let picture as ImageSignature:
            image = picture.image
        case let ink as InkSignature:
            DispatchQueue.main.async {
                draft.canvas.load(ink)
            }
            color = SignatureDefaults.palette.firstIndex(of: ink.color) ?? color
        default:
            break
        }
        draft.canvas.color = SignatureDefaults.palette[color]
    }

    private func _openImage() {
        image = ImagePicker.image()?.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    private func _drop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        _ = provider.loadDataRepresentation(for: .image) { data, _ in
            guard let data, let picture = NSImage(data: data)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
            DispatchQueue.main.async {
                image = picture
            }
        }
        return true
    }
}
