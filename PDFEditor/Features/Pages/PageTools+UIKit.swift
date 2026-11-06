#if os(iOS)
import SwiftUI
import UIKit

extension PageButtons {
    static let activated = UIApplication.didBecomeActiveNotification
}

extension TitledButton: View {
    var body: some View {
        Button(action: action) {
            Label {
                Text(title)
            } icon: {
                Image(systemName: symbol)
                    .foregroundColor(tint.map(Color.init(uiColor:)))
            }
        }
        .labelStyle(.titleAndIcon)
        .help(title)
    }
}
#endif
