import SwiftUI

enum PaperSize: String, CaseIterable, Identifiable {
    case letter
    case tabloid
    case ledger
    case legal
    case statement
    case executive
    case a0, a1, a2, a3, a4, a5, a6, a7, a8, a9, a10
    case b0, b1, b2, b3, b4, b5, b6, b7, b8, b9, b10
    case folio
    case quarto
    case tenByFourteen
    case halfLetter
    case archA, archB, archC, archD, archE, archE1
    case businessCard
    case custom

    var id: Self {
        self
    }

    var points: CGSize? {
        switch self {
        case .letter: CGSize(width: 612, height: 792)
        case .tabloid: CGSize(width: 792, height: 1224)
        case .ledger: CGSize(width: 1224, height: 792)
        case .legal: CGSize(width: 612, height: 1008)
        case .statement: CGSize(width: 396, height: 612)
        case .executive: CGSize(width: 540, height: 720)
        case .a0: CGSize(width: 2384, height: 3370)
        case .a1: CGSize(width: 1684, height: 2384)
        case .a2: CGSize(width: 1191, height: 1684)
        case .a3: CGSize(width: 842, height: 1191)
        case .a4: CGSize(width: 595, height: 842)
        case .a5: CGSize(width: 420, height: 595)
        case .a6: CGSize(width: 298, height: 420)
        case .a7: CGSize(width: 210, height: 298)
        case .a8: CGSize(width: 147, height: 210)
        case .a9: CGSize(width: 105, height: 147)
        case .a10: CGSize(width: 74, height: 105)
        case .b0: CGSize(width: 2834, height: 4008)
        case .b1: CGSize(width: 2004, height: 2834)
        case .b2: CGSize(width: 1417, height: 2004)
        case .b3: CGSize(width: 1001, height: 1417)
        case .b4: CGSize(width: 709, height: 1001)
        case .b5: CGSize(width: 499, height: 709)
        case .b6: CGSize(width: 354, height: 499)
        case .b7: CGSize(width: 249, height: 354)
        case .b8: CGSize(width: 176, height: 249)
        case .b9: CGSize(width: 125, height: 176)
        case .b10: CGSize(width: 88, height: 125)
        case .folio: CGSize(width: 612, height: 936)
        case .quarto: CGSize(width: 610, height: 780)
        case .tenByFourteen: CGSize(width: 720, height: 1008)
        case .halfLetter: CGSize(width: 396, height: 612)
        case .archA: CGSize(width: 648, height: 864)
        case .archB: CGSize(width: 864, height: 1296)
        case .archC: CGSize(width: 1296, height: 1728)
        case .archD: CGSize(width: 1728, height: 2592)
        case .archE: CGSize(width: 2592, height: 3456)
        case .archE1: CGSize(width: 2160, height: 3024)
        case .businessCard: CGSize(width: 252, height: 144)
        case .custom: nil
        }
    }

    var title: String {
        switch self {
        case .letter: String(localized: "US Letter")
        case .tabloid: String(localized: "Tabloid")
        case .ledger: String(localized: "Ledger")
        case .legal: String(localized: "US Legal")
        case .statement: String(localized: "Statement")
        case .executive: String(localized: "Executive")
        case .a0: String(localized: "A0")
        case .a1: String(localized: "A1")
        case .a2: String(localized: "A2")
        case .a3: String(localized: "A3")
        case .a4: String(localized: "A4")
        case .a5: String(localized: "A5")
        case .a6: String(localized: "A6")
        case .a7: String(localized: "A7")
        case .a8: String(localized: "A8")
        case .a9: String(localized: "A9")
        case .a10: String(localized: "A10")
        case .b0: String(localized: "B0")
        case .b1: String(localized: "B1")
        case .b2: String(localized: "B2")
        case .b3: String(localized: "B3")
        case .b4: String(localized: "B4")
        case .b5: String(localized: "B5")
        case .b6: String(localized: "B6")
        case .b7: String(localized: "B7")
        case .b8: String(localized: "B8")
        case .b9: String(localized: "B9")
        case .b10: String(localized: "B10")
        case .folio: String(localized: "Folio")
        case .quarto: String(localized: "Quarto")
        case .tenByFourteen: String(localized: "10x14")
        case .halfLetter: String(localized: "Half Letter")
        case .archA: String(localized: "Arch A")
        case .archB: String(localized: "Arch B")
        case .archC: String(localized: "Arch C")
        case .archD: String(localized: "Arch D")
        case .archE: String(localized: "Arch E")
        case .archE1: String(localized: "Arch E1")
        case .businessCard: String(localized: "Business Card")
        case .custom: String(localized: "Custom")
        }
    }

    static var presets: [PaperSize] {
        allCases.filter { $0 != .custom }
    }

    static var groups: [[PaperSize]] {
        let iso: [PaperSize] = [.a3, .a4, .a5, .b5], us: [PaperSize] = [.letter, .legal, .tabloid]
        return (Locale.current.isUS ? [us, iso] : [iso, us]) + [[.custom]]
    }

    static var local: PaperSize {
        Locale.current.isUS ? .letter : .a4
    }
}

extension UnitLength {
    static var paper: UnitLength {
        Locale.current.isUS ? .inches : .millimeters
    }

    var label: String {
        let formatter = MeasurementFormatter()
        formatter.unitStyle = .short
        return formatter.string(from: self)
    }

    var step: Double {
        self == .millimeters ? 1 : 0.1
    }
}

struct PaperFields: View {
    @Binding var size: CGSize
    let unit: UnitLength

    var body: some View {
        _field("Width", \.width)
        _field("Height", \.height)
    }

    private func _field(_ title: LocalizedStringKey, _ side: WritableKeyPath<CGSize, CGFloat>) -> some View {
        let points = Measurement(value: 1 / 72, unit: UnitLength.inches).converted(to: unit).value
        return NumberField(title, value: Binding(
            get: { size[keyPath: side] * points },
            set: { size[keyPath: side] = $0 / points }
        ), in: points ... Double(Float.greatestFiniteMagnitude) * points, step: unit.step, digits: 2, unit: unit.label)
    }
}
