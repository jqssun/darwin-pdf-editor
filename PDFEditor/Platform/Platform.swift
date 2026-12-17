import CoreGraphics
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

extension Locale {
    var isUS: Bool {
        #if os(iOS)
        guard #available(iOS 16, *) else { return _system == "U.S." }
        #endif
        return measurementSystem == .us
    }

    var isMetric: Bool {
        #if os(iOS)
        guard #available(iOS 16, *) else { return _system == "Metric" }
        #endif
        return measurementSystem == .metric
    }

    #if os(iOS)
    private var _system: String? {
        (self as NSLocale).object(forKey: .measurementSystem) as? String
    }
    #endif

    var languageID: String? {
        #if os(iOS)
        guard #available(iOS 16, *) else { return languageCode }
        #endif
        return language.languageCode?.identifier
    }
}

extension PlatformView {
    var backingLayer: CALayer? {
        layer
    }

    func takeFocus() {
        #if os(macOS)
        window?.makeFirstResponder(self)
        #else
        becomeFirstResponder()
        #endif
    }
}

extension PlatformColor {
    static var findHighlight: PlatformColor {
        #if os(macOS)
        .findHighlightColor
        #else
        .systemYellow
        #endif
    }

    static var text: PlatformColor {
        #if os(macOS)
        .textColor
        #else
        .label
        #endif
    }

    static var textBackground: PlatformColor {
        #if os(macOS)
        .textBackgroundColor
        #else
        .systemBackground
        #endif
    }
}

extension Platform {
    static func tip<T>(click: T, tap: T) -> T {
        #if os(iOS)
        return tap
        #else
        return click
        #endif
    }
}
