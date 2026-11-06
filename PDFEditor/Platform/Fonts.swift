#if os(macOS)
import AppKit
#else
import UIKit
#endif

extension PlatformFont {
    static var standard: PlatformFont {
        PlatformFont(name: "Helvetica", size: 12) ?? .systemFont(ofSize: 12)
    }
}
