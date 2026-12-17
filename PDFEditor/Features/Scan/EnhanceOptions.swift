import SwiftUI

struct EnhanceOptions: View {
    @ObservedObject var scan: ScanEngine

    var body: some View {
        MenuPicker("Color Filter", selection: $scan.enhance.filter) {
            ForEach(ColorFilter.allCases) { filter in
                Text(filter.title).tag(filter)
            }
        }
        Text(scan.enhance.filter.summary)
            .font(.caption)
            .foregroundStyle(.secondary)
        Toggle("Remove Distortion", isOn: $scan.enhance.flatten)
            .help("Distortion - visual artifacts in scanned image like shadows or bends")
        HStack {
            Toggle("Set Page Size", isOn: $scan.sizing)
            MenuPicker("Page Size", selection: $scan.paper, hidesLabel: true) {
                ForEach(Array(PaperSize.groups.enumerated()), id: \.offset) { index, group in
                    if index > 0 { Divider() }
                    ForEach(group) { paper in
                        Text(paper.title).tag(paper)
                    }
                }
            }
            .disabled(!scan.sizing)
        }
        if scan.paper == .custom {
            HStack(spacing: 4) {
                PaperFields(size: $scan.custom, unit: .paper)
                Text(UnitLength.paper.symbol)
            }
            .disabled(!scan.sizing)
        }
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
