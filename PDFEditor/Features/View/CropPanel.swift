import SwiftUI

struct CropPanel: View {
    @ObservedObject var marquee: MarqueeTool
    let doc: Doc
    @AppStorage("PDFEditor.reader.cropUnit") private var unit = CropUnit.points

    var body: some View {
        Form {
            Section {
                ForEach(Metric.allCases) { metric in
                    _field(metric)
                        .disabled(marquee.area == nil)
                }
            } header: {
                Text("Selection")
            } footer: {
                if marquee.area == nil {
                    Text("Draw selection with Rectangular Selection tool.")
                }
            }
            MenuPicker("Units", selection: $unit) {
                ForEach(CropUnit.allCases) { Text($0.title).tag($0) }
            }
        }
        .formStyle(.grouped)
    }

    private func _field(_ metric: Metric) -> some View {
        let range = _target.map { metric.range(for: $0.rect, box: $0.page.cropBox, media: $0.page.mediaBox) } ?? (0, 0)
        let value = Binding {
            _target.map { Double(metric.value(of: $0.rect, media: $0.page.mediaBox) / unit.points) } ?? 0
        } set: { (value: Double) in
            guard let target = _target else { return }
            marquee.set(metric.apply(CGFloat(value) * unit.points, to: target.rect, media: target.page.mediaBox), on: target.index)
        }
        return NumberField(
            metric.title,
            value: value,
            in: Double(range.lower / unit.points) ... Double(max(range.lower, range.upper) / unit.points),
            step: unit.step,
            digits: 2,
            unit: unit.label
        )
    }

    private var _target: (index: Int, rect: CGRect, page: Page)? {
        guard let area = marquee.area, let page = doc.page(at: area.page) else { return nil }
        return (area.page, area.rect, page)
    }
}

private enum Metric: CaseIterable, Identifiable {
    case left
    case top
    case width
    case height

    var id: Self {
        self
    }

    var title: LocalizedStringKey {
        switch self {
        case .left: "Left"
        case .top: "Top"
        case .width: "Width"
        case .height: "Height"
        }
    }

    func value(of rect: CGRect, media: CGRect) -> CGFloat {
        switch self {
        case .left: rect.minX
        case .top: media.maxY - rect.maxY
        case .width: rect.width
        case .height: rect.height
        }
    }

    func range(for rect: CGRect, box: CGRect, media: CGRect) -> (lower: CGFloat, upper: CGFloat) {
        switch self {
        case .left: (box.minX, box.maxX - rect.width)
        case .top: (media.maxY - box.maxY, media.maxY - box.maxY + box.height - rect.height)
        case .width: (4, box.maxX - rect.minX)
        case .height: (4, box.maxY - rect.minY)
        }
    }

    func apply(_ value: CGFloat, to rect: CGRect, media: CGRect) -> CGRect {
        switch self {
        case .left: CGRect(x: value, y: rect.minY, width: rect.width, height: rect.height)
        case .top: CGRect(x: rect.minX, y: media.maxY - value - rect.height, width: rect.width, height: rect.height)
        case .width: CGRect(x: rect.minX, y: rect.minY, width: value, height: rect.height)
        case .height: CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: value)
        }
    }
}

private enum CropUnit: Int, CaseIterable, Identifiable {
    case points
    case inches
    case centimeters

    var id: Self {
        self
    }

    var title: LocalizedStringKey {
        switch self {
        case .points: "Points"
        case .inches: "Inches"
        case .centimeters: "Centimeters"
        }
    }

    var points: CGFloat {
        switch self {
        case .points: 1
        case .inches: 72
        case .centimeters: 72 / 2.54
        }
    }

    var label: String {
        switch self {
        case .points: String(localized: "pt")
        case .inches: UnitLength.inches.label
        case .centimeters: UnitLength.centimeters.label
        }
    }

    var step: Double {
        self == .points ? 1 : 0.1
    }
}
