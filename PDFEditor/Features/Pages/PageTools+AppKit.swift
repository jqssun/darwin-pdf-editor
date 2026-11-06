#if os(macOS)
import AppKit
import SwiftUI

extension PageButtons {
    static let activated = NSApplication.didBecomeActiveNotification
}

extension TitledButton: NSViewRepresentable {
    func makeNSView(context: Context) -> NSButton {
        var image = NSImage(systemSymbolName: symbol, accessibilityDescription: title) ?? NSImage()
        if let tint { image = image.withSymbolConfiguration(.init(paletteColors: [tint])) ?? image }
        let button = NSButton(title: title, image: image, target: context.coordinator, action: #selector(Coordinator.fire))
        button.isBordered = false
        button.imagePosition = .imageLeading
        button.toolTip = title
        return button
    }

    func updateNSView(_ button: NSButton, context: Context) {
        context.coordinator.action = action
        button.isEnabled = context.environment.isEnabled
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(action)
    }

    final class Coordinator: NSObject {
        var action: () -> Void

        init(_ action: @escaping () -> Void) {
            self.action = action
        }

        @objc func fire() {
            action()
        }
    }
}
#endif
