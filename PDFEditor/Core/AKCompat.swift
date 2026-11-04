import Foundation

enum AKCompat {
    static let defaultsKey = "PDFEditor.akCompat"

    static var isOn: Bool {
        UserDefaults.standard.object(forKey: defaultsKey) as? Bool ?? true
    }
}
