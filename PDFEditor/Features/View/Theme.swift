#if os(macOS)
import AppKit
#else
import UIKit
#endif

enum Theme: Int, CaseIterable {
    case day
    case night
    case sepia

    static let key = "PDFEditor.reader.theme"
    static let changed = Notification.Name("PDFEditor.themeChanged")
    static let menuOrder: [Theme] = [.day, .sepia, .night]

    @MainActor
    static var current: Theme {
        get { Theme(rawValue: UserDefaults.standard.integer(forKey: key)) ?? .day }
        set {
            guard newValue != current else { return }
            UserDefaults.standard.set(newValue.rawValue, forKey: key)
            NotificationCenter.default.post(name: changed, object: nil)
        }
    }

    var title: String {
        switch self {
        case .day: String(localized: "Day")
        case .night: String(localized: "Night")
        case .sepia: String(localized: "Sepia")
        }
    }

    var rows: [[CGFloat]]? {
        switch self {
        case .day:
            nil
        case .night:
            Array(repeating: [-0.25, -0.25, -0.25, 0.75], count: 3)
        case .sepia:
            [[0.207, 0.407, 0.100, 0.247], [0.224, 0.441, 0.108, 0.165], [0.222, 0.438, 0.109, 0.094]]
        }
    }

    var gap: PlatformColor {
        switch self {
        case .day: .themeGap
        case .night: PlatformColor(red: 0.12549, green: 0.13333, blue: 0.13725, alpha: 1)
        case .sepia: PlatformColor(red: 0.90, green: 0.87, blue: 0.81, alpha: 1)
        }
    }

    var paper: PlatformColor {
        switch self {
        case .day: .white
        case .night: .black
        case .sepia: PlatformColor(red: 0.95, green: 0.93, blue: 0.83, alpha: 1)
        }
    }

    var edge: PlatformColor {
        self == .night ? .black : PlatformColor(white: 0.65, alpha: 1)
    }
}
