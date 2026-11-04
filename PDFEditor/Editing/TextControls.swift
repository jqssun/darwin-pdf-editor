import AppKit
import CoreText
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

    var title: String {
        switch self {
        case .left: String(localized: "Align Left")
        case .center: String(localized: "Center")
        case .right: String(localized: "Align Right")
        case .justify: String(localized: "Justify")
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

    var isBold: Bool {
        fontDescriptor.symbolicTraits.contains(.bold)
    }

    var isItalic: Bool {
        fontDescriptor.symbolicTraits.contains(.italic)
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

struct TextStyle {
    var family: Binding<String>
    var size: Binding<Double>
    var bold: Binding<Bool>
    var italic: Binding<Bool>
    var underline: Binding<Bool>?
    var strike: Binding<Bool>?
    var color: Binding<RGBA>
    var alignment: Binding<TextAlign>
    var alignments = TextAlign.allCases
}

struct TextStyleControls: View {
    let style: TextStyle

    var body: some View {
        FontControls(family: style.family, size: style.size, bold: style.bold, italic: style.italic)
        FontControls.trait("Underline", style.underline, true)
        if let strike = style.strike {
            FontControls.trait("Strikethrough", strike, true)
        }
        Picker("Alignment", selection: style.alignment) {
            ForEach(style.alignments, id: \.self) { align in
                Image(systemName: align.symbol)
                    .accessibilityLabel(align.title)
                    .help(align.title)
                    .tag(align)
            }
        }
        .pickerStyle(.segmented)
        LabeledContent("Text Color") {
            ColorWell(color: style.color)
        }
    }
}

struct FontControls: View {
    let family: Binding<String>
    let size: Binding<Double>
    let bold: Binding<Bool>
    let italic: Binding<Bool>
    @State private var groups: [[String]] = []

    var body: some View {
        let name = family.wrappedValue
        let faces = Self._faces(name)
        Picker("Font", selection: Binding(get: { name }, set: _pick)) {
            if !groups.joined().contains(name) {
                Text(Self._name(name)).tag(name)
            }
            ForEach(Array(groups.enumerated()), id: \.offset) { index, group in
                if index > 0 { Divider() }
                ForEach(group, id: \.self) { Text(Self._name($0)).tag($0) }
            }
        }
        .onAppear { groups = Self._groups() }
        LabeledContent("Size") {
            HStack {
                TextField("Size", value: size, formatter: Self._sizes)
                    .labelsHidden()
                Stepper("Size", value: size, in: 4 ... 200)
                    .labelsHidden()
            }
        }
        Self.trait("Bold", bold, faces.contains(.boldFontMask))
        Self.trait("Italic", italic, faces.contains(.italicFontMask))
    }

    static func trait(_ title: LocalizedStringKey, _ flag: Binding<Bool>?, _ available: Bool) -> some View {
        let enabled = flag != nil && available
        return Toggle(title, isOn: Binding(get: { enabled && flag?.wrappedValue == true }, set: { flag?.wrappedValue = $0 }))
            .disabled(!enabled)
    }

    private func _pick(_ name: String) {
        family.wrappedValue = name
        guard let recents = NSMutableFontCollection(name: .recentlyUsed) else { return }
        recents.addQuery(for: [NSFontDescriptor(name: name, size: 0)])
        try? NSFontCollection.show(recents, withName: .recentlyUsed, visibility: .user)
        groups = Self._groups()
    }

    private static let _sizes: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.positiveFormat = "#,##0"
        formatter.minimum = 2
        formatter.maximum = 200
        formatter.maximumFractionDigits = 0
        formatter.positiveSuffix = " " + String(localized: "pt")
        formatter.isLenient = true
        return formatter
    }()

    private static func _groups() -> [[String]] {
        [Array(_families(.recentlyUsed, sorted: false).reversed().prefix(6))]
            + [_families(.favorites, sorted: true), _families(.user, sorted: true)].filter { !$0.isEmpty }
    }

    private static func _name(_ family: String) -> String {
        NSFontManager.shared.localizedName(forFamily: family, face: nil)
    }

    private static func _families(_ name: NSFontCollection.Name, sorted: Bool) -> [String] {
        guard let collection = NSFontCollection(name: name) else { return [] }
        let options: CTFontCollectionCopyOptions = sorted ? [.unique, .standardSort] : .unique
        let ct = unsafeBitCast(collection, to: CTFontCollection.self)
        return CTFontCollectionCopyFontAttribute(ct, kCTFontFamilyNameAttribute, options) as? [String] ?? []
    }

    private static func _faces(_ family: String) -> NSFontTraitMask {
        (NSFontManager.shared.availableMembers(ofFontFamily: family) ?? []).reduce(into: []) { mask, member in
            if let traits = member[3] as? NSNumber { mask.formUnion(NSFontTraitMask(rawValue: traits.uintValue)) }
        }
    }
}
