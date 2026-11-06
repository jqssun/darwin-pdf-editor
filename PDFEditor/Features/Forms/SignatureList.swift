import SwiftUI

struct SignatureList: View {
    static func present(editor: DocumentEditor, from anchor: PopoverAnchor) {
        if let view = anchor.view, view.window != nil {
            _present(from: view, rect: view.bounds) { editor.use(SignatureTool($0)) }
        } else if let view = editor.host as? PlatformView {
            _present(from: view, rect: nil) { editor.use(SignatureTool($0)) }
        }
    }

    static func present(into widget: Annot, editor: DocumentEditor, from view: PlatformView) {
        var extra: [MenuNode] = [.action(String(localized: "Sign with Certificate…")) { DigitalSigning.sign(widget, editor: editor) }]
        if !SignaturePlacement.signatures(in: widget).isEmpty {
            extra.append(.action(String(localized: "Clear")) { SignaturePlacement.clear(widget, editor: editor) })
        }
        _present(from: view, rect: view.bounds, extra: extra) { SignaturePlacement.place($0, into: widget, editor: editor) }
    }

    private static func _present(
        from view: PlatformView,
        rect: CGRect?,
        extra: [MenuNode] = [],
        pick: @escaping (any Signature) -> Void
    ) {
        let presenter = view.presenter
        Popover.show(from: view, rect: rect) { close in
            let closing = extra.map { node -> MenuNode in
                guard case let .action(title, enabled, checked, run) = node else { return node }
                return .action(title, enabled: enabled, checked: checked) {
                    close()
                    run()
                }
            }
            return SignatureList(store: .shared, presenter: presenter, extra: closing) { signature in
                close()
                pick(signature)
            }
        }
    }

    @ObservedObject var store: SignatureStore
    let presenter: Presenter?
    var extra: [MenuNode] = []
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
                    pick(signature)
                } label: {
                    Image(platformImage: signature.thumbnail(height: 44))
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
            Group {
                Button("Customer Signature") { _create(saving: false) }
                MenuNodes(nodes: extra)
            }
            .buttonStyle(.borderless)
        }
        .padding(12)
        .frame(width: 260)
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
