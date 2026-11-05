import CoreText
import Foundation

enum FontResource {
    static let standard: Set = [
        "Times-Roman", "Times-Bold", "Times-Italic", "Times-BoldItalic", "Helvetica", "Helvetica-Bold", "Helvetica-Oblique",
        "Helvetica-BoldOblique", "Courier", "Courier-Bold", "Courier-Oblique", "Courier-BoldOblique", "Symbol", "ZapfDingbats"
    ]

    private static let builtin: [String: String.Encoding] = [
        "Symbol": String
            .Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.macSymbol.rawValue))),
        "ZapfDingbats": String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.macDingbats.rawValue))
        )
    ]

    static func make(_ base: String, in store: PDFStore) -> PDFValue? {
        let known = standard.contains(base)
        guard let font = FontResolver.font(named: base, size: 1000, rollback: known) else { return nil }
        let name = known ? base : CTFontCopyPostScriptName(font) as String
        let symbolic = builtin[base] != nil
        let format = (CTFontCopyAttribute(font, kCTFontFormatAttribute) as? NSNumber)?.uint32Value
        let outlines = [CTFontFormat.trueType, .openTypeTrueType].contains { $0.rawValue == format }
        let widths = (32 ... 255).map { PDFValue.real(_advance(text(UInt8($0), base: base), in: font)) }
        var dict: [String: PDFValue] = [
            "Type": .name("Font"), "Subtype": .name(!known && outlines ? "TrueType" : "Type1"), "BaseFont": .name(name),
            "FirstChar": .int(32), "LastChar": .int(255), "Widths": store.add(.array(widths)),
            "FontDescriptor": store.add(.dict(_descriptor(font, name: name, symbolic: symbolic)))
        ]
        if !symbolic { dict["Encoding"] = .name("WinAnsiEncoding") }
        return store.add(.dict(dict))
    }

    static func postScriptName(_ base: String) -> String? {
        standard.contains(base) ? base : FontResolver.font(named: base, size: 12, rollback: false)
            .map { CTFontCopyPostScriptName($0) as String }
    }

    static func text(_ code: UInt8, base: String) -> String? {
        if let encoding = builtin[base] { return String(bytes: [code], encoding: encoding) }
        switch code {
        case 0xA0: return " "
        case 0xAD: return "-"
        case 0x7F: return "\u{2022}"
        default: return String(bytes: [code], encoding: .windowsCP1252) ?? (code > 0x20 ? "\u{2022}" : nil)
        }
    }

    private static func _advance(_ text: String?, in font: PlatformFont) -> Double {
        guard let units = text.map({ Array($0.utf16) }), !units.isEmpty else { return 0 }
        var glyphs = [CGGlyph](repeating: 0, count: units.count)
        guard CTFontGetGlyphsForCharacters(font, units, &glyphs, units.count) else { return 0 }
        return CTFontGetAdvancesForGlyphs(font, .horizontal, glyphs, nil, glyphs.count)
    }

    private static func _descriptor(_ font: PlatformFont, name: String, symbolic: Bool) -> [String: PDFValue] {
        let traits = CTFontGetSymbolicTraits(font)
        let style = traits.rawValue & CTFontSymbolicTraits.traitClassMask.rawValue
        let serifs: [CTFontStylisticClass] = [
            .classOldStyleSerifs, .classTransitionalSerifs, .classModernSerifs, .classClarendonSerifs, .classSlabSerifs,
            .classFreeformSerifs
        ]
        var flags = symbolic ? 4 : 32
        if traits.contains(.traitMonoSpace) { flags |= 1 }
        if serifs.contains(where: { $0.rawValue == style }) { flags |= 2 }
        if style == CTFontStylisticClass.classScripts.rawValue { flags |= 8 }
        if traits.contains(.traitItalic) { flags |= 64 }
        let os2 = CTFontCopyTable(font, CTFontTableTag(kCTFontTableOS2), []) as Data?
        let weight = os2.flatMap { $0.count > 5 ? Double(Int($0[4]) << 8 | Int($0[5])) : nil } ?? (traits.contains(.traitBold) ? 700 : 400)
        let box = CTFontGetBoundingBox(font)
        return [
            "Type": .name("FontDescriptor"), "FontName": .name(name), "Flags": .int(flags),
            "FontBBox": .array([box.minX, box.minY, box.maxX, box.maxY].map { .int(Int($0.rounded())) }),
            "ItalicAngle": .real(CTFontGetSlantAngle(font)), "Ascent": .real(CTFontGetAscent(font)),
            "Descent": .real(-CTFontGetDescent(font)),
            "CapHeight": .real(CTFontGetCapHeight(font)), "StemV": .int(Int(50 + (weight / 65) * (weight / 65)))
        ]
    }
}
