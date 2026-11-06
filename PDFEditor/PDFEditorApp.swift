import SwiftUI

extension PDFEditorApp {
    static let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? ProcessInfo.processInfo.processName
}

struct SettingsView: View {
    @AppStorage(PrivateKey.defaultsKey) private var prefix = PrivateKey.fallback
    @AppStorage(AKCompat.defaultsKey) private var compat = true
    @State private var draft = PrivateKey.prefix

    var body: some View {
        Form {
            Toggle("Preview compatibility", isOn: $compat)
            FormTextField("Private Key Prefix", text: $draft)
            Text(
                "Private keys are written as \(prefix)_Name, a second-class name per ISO 32000 Annex E. Use four ASCII characters except whitespace, # and delimiters."
            )
            .font(.footnote)
            .foregroundStyle(PrivateKey.isValid(draft) ? Color.secondary : Color.red)
            .fixedSize(horizontal: false, vertical: true)
        }
        #if os(macOS)
        .padding(20)
        .frame(width: 380)
        #endif
        .onChange(of: draft) { if PrivateKey.isValid($0) { prefix = $0 } }
    }
}
