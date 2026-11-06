import SwiftUI

#if os(macOS)
struct ColorWell: NSViewRepresentable {
    @Binding var color: RGBA

    func makeNSView(context: Context) -> NSColorWell {
        let well = NSColorWell(style: .minimal)
        well.setContentHuggingPriority(.required, for: .horizontal)
        well.setContentHuggingPriority(.required, for: .vertical)
        well.target = context.coordinator
        well.action = #selector(Coordinator.changed(_:))
        return well
    }

    func updateNSView(_ well: NSColorWell, context: Context) {
        context.coordinator.color = $color
        if !RGBA(well.color).near(color) {
            well.color = color.platform
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(color: $color)
    }

    @MainActor
    final class Coordinator: NSObject {
        var color: Binding<RGBA>

        init(color: Binding<RGBA>) {
            self.color = color
        }

        @objc func changed(_ well: NSColorWell) {
            color.wrappedValue = RGBA(well.color)
        }
    }
}
#else
struct ColorWell: View {
    @Binding var color: RGBA

    var body: some View {
        ColorPicker(selection: Binding(get: { color.cg }, set: { color = RGBA(UIColor(cgColor: $0)) })) {
            EmptyView()
        }
        .labelsHidden()
    }
}
#endif
