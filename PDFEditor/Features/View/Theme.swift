import AppKit
import CoreImage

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

    var filters: [CIFilter] {
        let rows: [CIVector]
        switch self {
        case .day:
            return []
        case .night:
            let gray = CIVector(x: -0.25, y: -0.25, z: -0.25, w: 0)
            rows = [gray, gray, gray, CIVector(x: 0.75, y: 0.75, z: 0.75, w: 0)]
        case .sepia:
            rows = [
                CIVector(x: 0.207, y: 0.407, z: 0.100, w: 0),
                CIVector(x: 0.224, y: 0.441, z: 0.108, w: 0),
                CIVector(x: 0.222, y: 0.438, z: 0.109, w: 0),
                CIVector(x: 0.247, y: 0.165, z: 0.094, w: 0)
            ]
        }
        let color = CIFilter(name: "CIColorMatrix", parameters: [
            "inputRVector": rows[0],
            "inputGVector": rows[1],
            "inputBVector": rows[2],
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputBiasVector": rows[3]
        ])
        return [CIFilter(name: "CILinearToSRGBToneCurve"), color, CIFilter(name: "CISRGBToneCurveToLinear")].compactMap(\.self)
    }

    var gap: NSColor {
        switch self {
        case .day: .windowBackgroundColor
        case .night: NSColor(srgbRed: 0.12549, green: 0.13333, blue: 0.13725, alpha: 1)
        case .sepia: NSColor(srgbRed: 0.90, green: 0.87, blue: 0.81, alpha: 1)
        }
    }

    var paper: NSColor {
        switch self {
        case .day: .white
        case .night: .black
        case .sepia: NSColor(srgbRed: 0.95, green: 0.93, blue: 0.83, alpha: 1)
        }
    }

    var edge: NSColor {
        self == .night ? .black : NSColor(white: 0.65, alpha: 1)
    }
}
