import CoreGraphics
import SwiftUI

#if os(macOS)
import AppKit

typealias PlatformView = NSView
typealias LayerView = NSView
typealias PlatformColor = NSColor
typealias PlatformFont = NSFont
typealias PlatformImage = NSImage
typealias PlatformBezierPath = NSBezierPath
typealias PlatformViewRepresentable = NSViewRepresentable
typealias PlatformEdgeInsets = NSEdgeInsets
typealias Cursor = NSCursor
typealias HostingView = NSHostingView

extension CGContext {
    static var current: CGContext? {
        NSGraphicsContext.current?.cgContext
    }
}

extension NSView {
    var backingScale: CGFloat {
        window?.backingScaleFactor ?? 2
    }

    func fill(_ child: NSView) {
        child.frame = bounds
        child.autoresizingMask = [.width, .height]
        addSubview(child)
    }
}

extension NSScrollView {
    func scrollClip(to origin: CGPoint) {
        let clip = contentView
        scroll(clip, to: clip.constrainBoundsRect(CGRect(origin: origin, size: clip.bounds.size)).origin)
        reflectScrolledClipView(clip)
    }
}

enum Platform {
    static func beep() {
        NSSound.beep()
    }

    static func open(_ url: URL) {
        NSWorkspace.shared.open(url)
    }
}

extension NSColor {
    static var accent: NSColor {
        .controlAccentColor
    }

    static var secondaryLabel: NSColor {
        .secondaryLabelColor
    }

    static var selectedTextBackground: NSColor {
        .selectedTextBackgroundColor
    }

    var light: CGColor {
        var color = cgColor
        NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance { color = cgColor }
        return color
    }
}

extension CGColor {
    var ns: NSColor {
        NSColor(cgColor: self) ?? .black
    }
}

extension Color {
    static var separator: Color {
        Color(nsColor: .separatorColor)
    }
}
#else
import UIKit

typealias PlatformView = UIView
typealias PlatformColor = UIColor
typealias PlatformFont = UIFont
typealias PlatformImage = UIImage
typealias PlatformBezierPath = UIBezierPath
typealias PlatformViewRepresentable = UIViewRepresentable
typealias PlatformEdgeInsets = UIEdgeInsets

class LayerView: UIView {
    override func setNeedsDisplay() {
        super.setNeedsDisplay()
        layer.setNeedsDisplay()
    }
}

extension UIColor {
    convenience init(srgbRed red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        self.init(red: red, green: green, blue: blue, alpha: alpha)
    }
}

extension CGContext {
    static var current: CGContext? {
        UIGraphicsGetCurrentContext()
    }
}

extension UIView {
    var backingScale: CGFloat {
        window?.screen.scale ?? traitCollection.displayScale
    }

    var needsDisplay: Bool {
        get { layer.needsDisplay() }
        set { if newValue { setNeedsDisplay() } }
    }

    func fill(_ child: UIView) {
        child.frame = bounds
        child.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(child)
    }
}

extension UIView.AutoresizingMask {
    static let width = flexibleWidth
    static let height = flexibleHeight
}

extension UIBezierPath {
    convenience init(roundedRect rect: CGRect, xRadius: CGFloat, yRadius: CGFloat) {
        self.init()
        cgPath = CGPath(roundedRect: rect, cornerWidth: xRadius, cornerHeight: yRadius, transform: nil)
    }

    func line(to point: CGPoint) {
        addLine(to: point)
    }
}

final class HostingView<Content: View>: UIView {
    private let host: UIHostingController<Content>

    init(rootView: Content) {
        host = UIHostingController(rootView: rootView)
        super.init(frame: .zero)
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: trailingAnchor),
            host.view.topAnchor.constraint(equalTo: topAnchor),
            host.view.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        nil
    }
}

enum Platform {
    @MainActor
    static func beep() {
        UINotificationFeedbackGenerator().notificationOccurred(.error)
    }

    @MainActor
    static func open(_ url: URL) {
        UIApplication.shared.open(url)
    }
}

extension UIColor {
    static var accent: UIColor {
        .tintColor
    }

    static var selectedTextBackground: UIColor {
        UIColor(red: 0.8, green: 0.87, blue: 0.97, alpha: 1)
    }

    var light: CGColor {
        resolvedColor(with: UITraitCollection(userInterfaceStyle: .light)).cgColor
    }
}

extension CGColor {
    var ns: UIColor {
        UIColor(cgColor: self)
    }
}

extension Color {
    static var separator: Color {
        Color(uiColor: .separator)
    }
}

extension NSAttributedString {
    convenience init?(rtf data: Data, documentAttributes dict: AutoreleasingUnsafeMutablePointer<NSDictionary?>?) {
        try? self.init(data: data, options: [.documentType: DocumentType.rtf], documentAttributes: dict)
    }

    func rtf(from range: NSRange, documentAttributes dict: [DocumentAttributeKey: Any] = [:]) -> Data? {
        try? data(from: range, documentAttributes: dict.merging([.documentType: DocumentType.rtf]) { $1 })
    }
}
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
}

struct KeyModifiers: OptionSet, Hashable, Sendable {
    let rawValue: Int

    static let shift = KeyModifiers(rawValue: 1 << 0)
    static let control = KeyModifiers(rawValue: 1 << 1)
    static let option = KeyModifiers(rawValue: 1 << 2)
    static let command = KeyModifiers(rawValue: 1 << 3)
}

struct PointerEvent {
    enum Device {
        case pointer
        case stylus
        case forceTouch
    }

    var location: CGPoint
    var windowLocation = CGPoint.zero
    var modifierFlags: KeyModifiers = []
    var clickCount = 1
    var timestamp: TimeInterval = 0
    var device = Device.pointer
    var pressure: CGFloat = 1
    var stage = 0
    var isPressed = false
    var isTouch = false
    #if os(macOS)
    var native: NSEvent?
    #endif
}

enum KeyCommand: Hashable {
    enum Direction {
        case up
        case down
        case left
        case right
    }

    case cancel
    case newline
    case tab
    case backtab
    case press
    case deleteBackward
    case deleteForward
    case move(Direction, extend: Bool = false)
    case pageUp
    case pageDown
    case home
    case end

    static let nudges: [KeyCommand: CGVector] = [
        .move(.left): CGVector(dx: -1, dy: 0),
        .move(.right): CGVector(dx: 1, dy: 0),
        .move(.down): CGVector(dx: 0, dy: -1),
        .move(.up): CGVector(dx: 0, dy: 1),
        .move(.left, extend: true): CGVector(dx: -10, dy: 0),
        .move(.right, extend: true): CGVector(dx: 10, dy: 0),
        .move(.down, extend: true): CGVector(dx: 0, dy: -10),
        .move(.up, extend: true): CGVector(dx: 0, dy: 10)
    ]
}

struct MenuState {
    var enabled = true
    var checked: Bool?
    var title: String?
    var hidden: Bool?
}

final class MenuSender: NSObject {
    let tag: Int

    init(tag: Int) {
        self.tag = tag
    }
}
