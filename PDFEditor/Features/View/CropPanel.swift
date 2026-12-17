import SwiftUI

struct CropPanel: View {
    @ObservedObject var marquee: MarqueeTool
    let doc: Doc
    @AppStorage("PDFEditor.reader.cropUnit") private var unit = CropUnit.points

    var body: some View {
        Form {
            Section {
                ForEach(Metric.allCases) { metric in
                    FormTextField(metric.title, value: _binding(metric), format: .number.precision(.fractionLength(0 ... 2)))
                        .multilineTextAlignment(.trailing)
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

    private func _binding(_ metric: Metric) -> Binding<Double?> {
        Binding {
            guard let area = marquee.area, let page = doc.page(at: area.page) else { return nil }
            return Double(metric.value(of: area.rect, media: page.mediaBox) / unit.points)
        } set: { value in
            guard let value, let area = marquee.area, let page = doc.page(at: area.page) else { return }
            let range = metric.range(for: area.rect, box: page.cropBox, media: page.mediaBox)
            let wanted = CGFloat(value) * unit.points
            let clamped = wanted < range.lower ? range.lower : wanted > range.upper ? range.upper : wanted
            if clamped != wanted { Platform.beep() }
            marquee.set(metric.apply(clamped, to: area.rect, media: page.mediaBox), on: area.page)
        }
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
}
