import SwiftUI

struct SignatureList: View {
    static func present(into widget: Annot, editor: DocumentEditor, from view: PlatformView) {
        var extra: [MenuNode] = [.action(String(localized: "Sign with Certificate…")) { DigitalSigning.sign(widget, editor: editor) }]
        if !SignaturePlacement.signatures(in: widget).isEmpty {
            extra.append(.action(String(localized: "Clear")) { SignaturePlacement.clear(widget, editor: editor) })
        }
        let presenter = view.presenter
        Popover.show(from: view, rect: view.bounds) { close in
            let closing = extra.map { node -> MenuNode in
                guard case let .action(title, enabled, checked, run) = node else { return node }
                return .action(title, enabled: enabled, checked: checked) {
                    close()
                    run()
                }
            }
            return SignatureList(store: .shared, presenter: presenter, extra: closing) { signature in
                close()
                SignaturePlacement.place(signature, into: widget, editor: editor)
            }
            .padding(12)
            .frame(width: 260)
        }
    }

    @ObservedObject var store: SignatureStore
    let presenter: Presenter?
    var extra: [MenuNode] = []
    var selected: String?
    let pick: (any Signature) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("My Signatures")
                    .font(.headline)
                Spacer()
                Button {
                    _create(saving: true)
                } label: {
                    Label("Add signature", systemImage: "plus")
                        .labelStyle(.iconOnly)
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
                    pick(signature)
                } label: {
                    Image(platformImage: signature.thumbnail(height: 44))
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 6))
                        .picked(signature.uid == selected)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Signature")
                .contextMenu {
                    Button("Edit") { _edit(signature) }
                    Button("Delete") { store.remove(signature) }
                }
            }
            Divider()
            Group {
                Button("Customer Signature") { _create(saving: false) }
                MenuNodes(nodes: extra)
            }
            .buttonStyle(.borderless)
        }
    }

    private func _create(saving: Bool) {
        SignatureEditorPanel.run(on: presenter) { signature in
            if saving {
                store.add(signature)
            }
            pick(signature)
        }
    }

    private func _edit(_ signature: any Signature) {
        SignatureEditorPanel.run(editing: signature, on: presenter) { edited in
            store.replace(signature, with: edited)
        }
    }
}
