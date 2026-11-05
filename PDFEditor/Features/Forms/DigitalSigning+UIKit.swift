#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers

extension DigitalSigning {
    static func store(_ data: Data, password: String) -> OSStatus {
        var items: CFArray?
        let status = SecPKCS12Import(data as CFData, [kSecImportExportPassphrase: password] as CFDictionary, &items)
        guard status == errSecSuccess else { return status }
        for item in items as? [[CFString: Any]] ?? [] {
            let refs = [item[kSecImportItemIdentity]].compactMap(\.self) + (item[kSecImportItemCertChain] as? [Any] ?? [])
            for ref in refs {
                SecItemAdd([kSecValueRef: ref] as CFDictionary, nil)
            }
        }
        return errSecSuccess
    }
}

struct IdentityPicker: View {
    let done: (SecIdentity?) -> Void
    @State private var identities = DigitalSigning.identities
    @State private var choice: Int?
    @State private var importing = false
    @State private var finished = false

    var body: some View {
        NavigationView {
            List {
                Section {
                    ForEach(identities.indices, id: \.self) { index in
                        Button {
                            choice = index
                        } label: {
                            HStack {
                                Text(identities[index].certificate?.summary ?? "")
                                    .foregroundColor(.primary)
                                Spacer()
                                if choice == index {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } header: {
                    Text("Choose a certificate to sign with.")
                } footer: {
                    if identities.isEmpty {
                        Text("No signing certificates") + Text(verbatim: "\n")
                            + Text("Import a certificate with its private key to sign digitally.")
                    }
                }
                Section {
                    Button("Import Certificate…") { importing = true }
                }
            }
            .navigationTitle("Sign with Certificate")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { _finish(nil) }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Continue") { _finish(choice.map { identities[$0] }) }
                        .disabled(choice == nil)
                }
            }
        }
        .navigationViewStyle(.stack)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.pkcs12]) { result in
            if case let .success(url) = result { Task { await _import(url) } }
        }
        .onAppear(perform: _reload)
        .onDisappear { _finish(nil) }
    }

    private func _reload() {
        identities = DigitalSigning.identities
        choice = identities.isEmpty ? nil : min(choice ?? 0, identities.count - 1)
    }

    private func _finish(_ identity: SecIdentity?) {
        guard !finished else { return }
        finished = true
        done(identity)
    }

    private func _import(_ url: URL) async {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            return DigitalSigning.notify(error.localizedDescription, info: "")
        }
        guard let password = await PasswordPrompt.ask(url.lastPathComponent) else { return }
        let status = DigitalSigning.store(data, password: password)
        if status != errSecSuccess {
            DigitalSigning.notify(DigitalSignature.Failure(status: status).localizedDescription, info: "")
        }
        _reload()
    }
}
#endif
