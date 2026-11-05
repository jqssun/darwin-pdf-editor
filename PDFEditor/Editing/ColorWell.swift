import SwiftUI

#if os(macOS)
typealias PlatformColorWell = NSColorWell

extension NSColorWell {
    var rgba: RGBA {
        get { RGBA(color) }
        set { color = newValue.ns }
    }
}

struct ColorWell: NSViewRepresentable {
    @Binding var color: RGBA

    func makeNSView(context: Context) -> NSColorWell {
        let well = NSColorWell(style: .minimal)
        well.setContentHuggingPriority(.required, for: .horizontal)
        well.setContentHuggingPriority(.required, for: .vertical)
        well.target = context.coordinator
        well.action = #selector(ColorWellCoordinator.changed(_:))
        return well
    }

    func updateNSView(_ well: NSColorWell, context: Context) {
        context.coordinator.update(well, to: $color)
    }

    func makeCoordinator() -> ColorWellCoordinator {
        ColorWellCoordinator(color: $color)
    }
}
#else
typealias PlatformColorWell = UIColorWell

extension UIColorWell {
    var rgba: RGBA {
        get { selectedColor.map { RGBA($0) } ?? .clear }
        set { selectedColor = newValue.ns }
    }
}

struct ColorWell: UIViewRepresentable {
    @Binding var color: RGBA

    func makeUIView(context: Context) -> UIColorWell {
        let well = UIColorWell()
        well.supportsAlpha = true
        well.setContentHuggingPriority(.required, for: .horizontal)
        well.setContentHuggingPriority(.required, for: .vertical)
        well.addTarget(context.coordinator, action: #selector(ColorWellCoordinator.changed(_:)), for: .valueChanged)
        return well
    }

    func updateUIView(_ well: UIColorWell, context: Context) {
        context.coordinator.update(well, to: $color)
    }

    func makeCoordinator() -> ColorWellCoordinator {
        ColorWellCoordinator(color: $color)
    }
}
#endif

@MainActor
final class ColorWellCoordinator: NSObject {
    private var color: Binding<RGBA>

    init(color: Binding<RGBA>) {
        self.color = color
    }

    func update(_ well: PlatformColorWell, to color: Binding<RGBA>) {
        self.color = color
        if !well.rgba.near(color.wrappedValue) {
            well.rgba = color.wrappedValue
        }
    }

    @objc func changed(_ well: PlatformColorWell) {
        color.wrappedValue = well.rgba
    }
}
