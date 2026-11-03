import SwiftUI

struct EnhanceOptions: View {
    @ObservedObject var session: ScanSession

    var body: some View {
        Picker("Color Filter", selection: $session.enhance.filter) {
            ForEach(ColorFilter.allCases) { filter in
                Text(filter.title).tag(filter)
            }
        }
        .fixedSize()
        Text(session.enhance.filter.summary)
            .font(.caption)
            .foregroundStyle(.secondary)
        HStack {
            Divider()
            Toggle("Remove Distortion", isOn: $session.enhance.flatten)
                .help("Distortion - visual artifacts in scanned image like shadows or bends")
        }
        HStack {
            Divider()
            Toggle("Set Page Size", isOn: $session.sizing)
            Picker("Page Size", selection: $session.paper) {
                ForEach(Array(PaperSize.groups.enumerated()), id: \.offset) { index, group in
                    if index > 0 { Divider() }
                    ForEach(group) { paper in
                        Text(paper.title).tag(paper)
                    }
                }
            }
            .labelsHidden()
            .fixedSize()
            .disabled(!session.sizing)
        }
        if session.paper == .custom {
            HStack(spacing: 4) {
                _field("Width", \.width)
                Text("×")
                _field("Height", \.height)
                Text(_unit.symbol)
            }
            .disabled(!session.sizing)
        }
    }

    private var _unit: UnitLength {
        Locale.current.measurementSystem == .us ? .inches : .millimeters
    }

    private func _field(_ title: LocalizedStringKey, _ side: WritableKeyPath<CGSize, CGFloat>) -> some View {
        let points = Measurement(value: 1 / 72, unit: UnitLength.inches).converted(to: _unit).value
        return TextField(title, value: Binding(
            get: { session.custom[keyPath: side] * points },
            set: { session.custom[keyPath: side] = max($0, 1) / points }
        ), format: .number.precision(.fractionLength(0 ... 2)))
            .frame(width: 56)
    }
}

extension ColorFilter {
    var title: LocalizedStringKey {
        switch self {
        case .none: "No Filter"
        case .blackAndWhite: "Black & White"
        case .colorScan: "Color Scan"
        }
    }

    var summary: LocalizedStringKey {
        switch self {
        case .none: "Enhance filter is disabled"
        case .blackAndWhite: "Changes contrast and removes color"
        case .colorScan: "Changes contrast, but saves colors"
        }
    }
}

extension PaperSize {
    var title: LocalizedStringKey {
        switch self {
        case .a3: "A3"
        case .a4: "A4"
        case .a5: "A5"
        case .b5: "B5"
        case .letter: "US Letter"
        case .legal: "US Legal"
        case .tabloid: "Tabloid"
        case .custom: "Custom"
        }
    }
}
