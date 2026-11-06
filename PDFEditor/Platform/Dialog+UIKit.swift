#if os(iOS)
import SwiftUI

extension Dialog: View {
    var body: some View {
        NavigationView {
            Form {
                content
                side
                if hasBar {
                    Section { HStack { bar } }
                        .buttonStyle(.borderless)
                }
                if let status {
                    Section {
                        HStack {
                            ProgressView()
                            Text(status)
                        }
                    }
                }
            }
            .navigationTitle(title ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel, action: buttons.onCancel)
                        .keyboardShortcut(.cancelAction)
                        .disabled(busy)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(buttons.title, action: buttons.onConfirm)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!buttons.enabled || busy)
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}

extension DialogButtons {
    var cancel: some View {
        EmptyView()
    }

    var confirm: some View {
        EmptyView()
    }
}

extension DialogGroup: View {
    @ViewBuilder var body: some View {
        if style == .panel {
            Section(title) {
                content
                    .frame(maxWidth: .infinity)
            }
        } else {
            Section(title) { content }
        }
    }
}
#endif
