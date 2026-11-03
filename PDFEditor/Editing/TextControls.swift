import AppKit
import SwiftUI

enum TextAlign: String, Codable, CaseIterable {
    case left, center, right, justify

    init(_ alignment: NSTextAlignment) {
        switch alignment {
        case .center: self = .center
        case .right: self = .right
        case .justified: self = .justify
        default: self = .left
        }
    }

    init(css: String) {
        self = Self(rawValue: css.lowercased()) ?? .left
    }

    var ns: NSTextAlignment {
        switch self {
        case .left: .left
        case .center: .center
        case .right: .right
        case .justify: .justified
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .left: "Align Left"
        case .center: "Center"
        case .right: "Align Right"
        case .justify: "Justify"
        }
    }

    var symbol: String {
        self == .justify ? "text.justify" : "text.align" + rawValue
    }
}

extension NSFont {
    static var standard: NSFont {
        NSFont(name: "Helvetica", size: 12) ?? .systemFont(ofSize: 12)
    }

    func with(_ trait: NSFontTraitMask, _ on: Bool) -> NSFont {
        on ? NSFontManager.shared.convert(self, toHaveTrait: trait) : NSFontManager.shared.convert(self, toNotHaveTrait: trait)
    }
}

extension NSParagraphStyle {
    func aligned(_ alignment: NSTextAlignment) -> NSParagraphStyle {
        let style = mutableCopy() as? NSMutableParagraphStyle ?? NSMutableParagraphStyle()
        style.alignment = alignment
        return style
    }
}

struct TextStyleControls: View {
    @Binding var family: String
    @Binding var size: Double
    @Binding var bold: Bool
    @Binding var italic: Bool
    var underline: Binding<Bool>?
    var strike: Binding<Bool>?
    @Binding var alignment: TextAlign
    var alignments = TextAlign.allCases

    var body: some View {
        LabeledContent("Font") {
            Menu {
                ForEach(NSFontManager.shared.availableFontFamilies, id: \.self) { name in
                    Button(name) { family = name }
                }
            } label: {
                Text(family)
            }
            .fixedSize()
        }
        LabeledContent("Font Size") {
            HStack(spacing: 2) {
                TextField("Font Size", value: $size, format: .number.precision(.fractionLength(0 ... 1)))
                    .frame(width: 40)
                Stepper("Font Size", value: $size, in: 1 ... 400)
            }
            .labelsHidden()
        }
        HStack(spacing: 2) {
            ToolButton("Bold", symbol: "bold", isOn: $bold)
            ToolButton("Italic", symbol: "italic", isOn: $italic)
            if let underline {
                ToolButton("Underline", symbol: "underline", isOn: underline)
            }
            if let strike {
                ToolButton("Strikethrough", symbol: "strikethrough", isOn: strike)
            }
        }
        .labelStyle(.iconOnly)
        Picker("Alignment", selection: $alignment) {
            ForEach(alignments, id: \.self) { align in
                Label(align.title, systemImage: align.symbol).tag(align)
            }
        }
        .pickerStyle(.segmented)
        .labelStyle(.iconOnly)
        .fixedSize()
    }
}
