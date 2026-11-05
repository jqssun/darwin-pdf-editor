import SwiftUI

struct EnhanceOptions: View {
    @ObservedObject var session: ScanSession

    var body: some View {
        MenuPicker("Color Filter", selection: $session.enhance.filter) {
            ForEach(ColorFilter.allCases) { filter in
                Text(filter.title).tag(filter)
            }
        }
        Text(session.enhance.filter.summary)
            .font(.caption)
            .foregroundStyle(.secondary)
        Toggle("Remove Distortion", isOn: $session.enhance.flatten)
            .help("Distortion - visual artifacts in scanned image like shadows or bends")
        HStack {
            Toggle("Set Page Size", isOn: $session.sizing)
            MenuPicker("Page Size", selection: $session.paper) {
                ForEach(Array(PaperSize.groups.enumerated()), id: \.offset) { index, group in
                    if index > 0 { Divider() }
                    ForEach(group) { paper in
                        Text(paper.title).tag(paper)
                    }
                }
            }
            .labelsHidden()
            .disabled(!session.sizing)
        }
        if session.paper == .custom {
            HStack(spacing: 4) {
                PaperFields(size: $session.custom, unit: .paper)
                Text(UnitLength.paper.symbol)
            }
            .disabled(!session.sizing)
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
