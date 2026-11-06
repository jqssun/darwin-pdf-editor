#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers

extension DigitalSigning {
    static func importIdentity(_ data: Data, password: String) throws -> SecIdentity? {
        var items: CFArray?
        let status = SecPKCS12Import(data as CFData, [kSecImportExportPassphrase: password] as CFDictionary, &items)
        guard status == errSecSuccess else { throw DigitalSignature.Failure(status: status) }
        var imported: SecIdentity?
        for item in items as? [[CFString: Any]] ?? [] {
            if let identity = item[kSecImportItemIdentity] {
                let status = SecItemAdd([kSecValueRef: identity] as CFDictionary, nil)
                guard status == errSecSuccess || status == errSecDuplicateItem else { throw DigitalSignature.Failure(status: status) }
                imported = imported ?? (identity as! SecIdentity)
            }
            for cert in item[kSecImportItemCertChain] as? [Any] ?? [] {
                SecItemAdd([kSecValueRef: cert] as CFDictionary, nil)
            }
        }
        return imported
    }
}

struct IdentityPicker: View {
    let presenter: Presenter?
    let done: (SecIdentity?) -> Void
    @State private var identities: [SecIdentity] = []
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
        .onAppear { _reload() }
        .onDisappear { _finish(nil) }
    }

    private func _reload(selecting identity: SecIdentity? = nil) {
        identities = DigitalSigning.identities
        let cert = identity?.certificate.map { SecCertificateCopyData($0) as Data }
        let index = cert.flatMap { cert in identities.firstIndex { $0.certificate.map { SecCertificateCopyData($0) as Data } == cert } }
        choice = identities.isEmpty ? nil : index ?? min(choice ?? 0, identities.count - 1)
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
            return DigitalSigning.notify(error.localizedDescription, info: "", on: presenter)
        }
        guard let password = await PasswordPrompt.ask(url.lastPathComponent, on: presenter) else { return }
        do {
            try _reload(selecting: DigitalSigning.importIdentity(data, password: password))
        } catch {
            DigitalSigning.notify(error.localizedDescription, info: "", on: presenter)
            _reload()
        }
    }
}
#endif
