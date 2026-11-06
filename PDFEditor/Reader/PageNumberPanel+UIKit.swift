#if os(iOS)
import UIKit

@MainActor
enum PageNumberPanel {
    static func ask(_ text: String, numeric: Bool, on presenter: Presenter) async -> String? {
        await UIAlertController.prompt(String(localized: "Page Number"), message: String(localized: "Go to page:"), on: presenter) {
            $0.text = text
            $0.keyboardType = numeric ? .numberPad : .default
        }
    }
}
#endif
