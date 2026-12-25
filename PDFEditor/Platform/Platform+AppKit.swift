#if os(macOS)
import AppKit
import SwiftUI

typealias PlatformView = NSView
typealias PlatformResponder = NSResponder
typealias PlatformColor = NSColor
typealias PlatformFont = NSFont
typealias PlatformImage = NSImage
typealias PlatformBezierPath = NSBezierPath
typealias PlatformViewRepresentable = NSViewRepresentable
typealias PlatformEdgeInsets = NSEdgeInsets
typealias Presenter = NSWindow
typealias Cursor = NSCursor
typealias HostingView = NSHostingView

extension CGContext {
    static var current: CGContext? {
        NSGraphicsContext.current?.cgContext
    }
}

class LayerView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    required init?(coder: NSCoder) {
        nil
    }

    override var isFlipped: Bool {
        true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}

extension NSView {
    var backingScale: CGFloat {
        window?.backingScaleFactor ?? 2
    }

    var isOnScreen: Bool {
        window?.occlusionState.contains(.visible) == true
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
    var platform: NSColor {
        NSColor(cgColor: self) ?? .black
    }
}

extension Color {
    static var separator: Color {
        Color(nsColor: .separatorColor)
    }
}
#endif
