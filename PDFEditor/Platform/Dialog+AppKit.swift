#if os(macOS)
import SwiftUI

extension Dialog: View {
    @ViewBuilder var body: some View {
        if hasSide {
            HStack(alignment: .top, spacing: 20) {
                VStack(alignment: alignment, spacing: spacing) {
                    _title
                    content
                }
                .frame(width: width)
                VStack(alignment: .leading, spacing: spacing) {
                    side
                    Spacer()
                    _row
                }
            }
            .padding(20)
        } else {
            VStack(alignment: alignment, spacing: spacing) {
                _title
                content
                _row
            }
            .frame(width: width)
            .padding(20)
        }
    }

    @ViewBuilder private var _title: some View {
        if let title {
            Text(title)
                .font(.headline)
        }
    }

    private var _row: some View {
        HStack {
            if hasBar {
                bar
            } else {
                if let status {
                    ProgressView()
                        .controlSize(.small)
                    Text(status)
                }
                Spacer()
                buttons.cancel
                buttons.confirm
            }
        }
        .disabled(busy)
    }
}

extension DialogButtons {
    var cancel: some View {
        Button("Cancel", role: .cancel, action: onCancel)
            .keyboardShortcut(.cancelAction)
    }

    var confirm: some View {
        Button(title, action: onConfirm)
            .keyboardShortcut(.defaultAction)
            .disabled(!enabled)
    }
}

extension DialogGroup: View {
    @ViewBuilder var body: some View {
        switch style {
        case .box:
            GroupBox(title) {
                VStack(alignment: .leading) { content }
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .form:
            GroupBox(title) { Form { content } }
        case .panel:
            Text(title)
                .font(.headline)
            content
        }
    }
}
#endif
