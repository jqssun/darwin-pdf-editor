import AppKit
import SwiftUI

struct SignatureButton: View {
    @ObservedObject var editor: DocumentEditor
    @ObservedObject private var store = SignatureStore.shared
    @State private var shown = false

    var body: some View {
        Button {
            shown.toggle()
        } label: {
            Label("Signature", systemImage: "signature")
        }
        .help("Signature")
        .background(editor.tool is SignatureTool ? Color.accentColor.opacity(0.2) : .clear, in: RoundedRectangle(cornerRadius: 6))
        .popover(isPresented: $shown, arrowEdge: .bottom) {
            SignatureList(store: store) { signature, type in
                shown = false
                editor.use(SignatureTool(signature, type: type))
            }
        }
    }
}

struct SignatureList: View {
    static func present(editor: DocumentEditor) {
        Popover.show { close in
            SignatureList(store: .shared) { signature, type in
                close()
                editor.use(SignatureTool(signature, type: type))
            }
        }
    }

    @ObservedObject var store: SignatureStore
    let pick: (any Signature, SignatureType) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("My Signatures")
                    .font(.headline)
                Spacer()
                Button {
                    _create(.mine)
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(.borderless)
                .help("Add signature")
            }
            if store.mine.isEmpty {
                Text("Add signatures")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 60)
            }
            ForEach(store.mine, id: \.uid) { signature in
                Button {
                    pick(signature, .mine)
                } label: {
                    Image(nsImage: signature.thumbnail(height: 44))
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button("Edit") { _edit(signature) }
                    Button("Delete") { store.remove(signature) }
                }
            }
            Divider()
            Button("Customer Signature") { _create(.customer) }
                .buttonStyle(.borderless)
        }
        .padding(12)
        .frame(width: 260)
    }

    private func _create(_ type: SignatureType) {
        SignatureEditorPanel.run(in: NSApp.mainWindow, type: type) { signature in
            if type == .mine {
                store.add(signature)
            }
            pick(signature, type)
        }
    }

    private func _edit(_ signature: any Signature) {
        SignatureEditorPanel.run(in: NSApp.mainWindow, type: .mine, editing: signature) { edited in
            store.replace(signature, with: edited)
        }
    }
}
