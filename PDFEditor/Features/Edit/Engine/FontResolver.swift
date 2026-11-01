import AppKit

enum FontResolver {
    private static let table = [
        "Times-Roman": "TimesNewRomanPSMT", "Times-Bold": "TimesNewRomanPS-BoldMT", "Times-Italic": "TimesNewRomanPS-ItalicMT",
        "Times-BoldItalic": "TimesNewRomanPS-BoldItalicMT", "Tahoma": "Helvetica", "Tahoma,Bold": "Helvetica-Bold", "PTSans": "Helvetica",
        "Webdings": "Helvetica", "ComicSansMS": "MarkerFelt-Thin", "ComicSansMS,Bold": "MarkerFelt-Thin",
        "BrushScriptMT,Italic": "MarkerFelt-Thin", "HiraKakuPro-W3": "HiraKakuProN-W3", "ZapfDingbats": "ZapfDingbatsITC"
    ]

    static func font(named raw: String, size: CGFloat, rollback: Bool = true) -> NSFont? {
        let name = raw.count > 7 && raw.dropFirst(6).first == "+" ? String(raw.dropFirst(7)) : raw
        if let font = NSFont(name: name, size: size) { return font }
        if let mapped = table[name], let font = NSFont(name: mapped, size: size) { return font }
        let parts = name.split(whereSeparator: { " -,".contains($0) }).map(String.init)
        let traits = parts.dropFirst().joined().lowercased()
        let bold = traits.contains("bold") || traits.contains("black") || traits.contains("heavy")
        let italic = traits.contains("italic") || traits.contains("oblique")
        if let family = parts.first {
            for candidate in [family, _spaced(family), family.replacingOccurrences(of: "MT", with: "")] {
                if let font = _font(family: candidate, size: size, bold: bold, italic: italic) { return font }
            }
        }
        guard rollback else { return nil }
        let lower = name.lowercased()
        let serif = lower.contains("times") || lower.contains("serif") && !lower.contains("sans") || lower.contains("georgia")
        let fixed = lower.contains("courier") || lower.contains("mono")
        return _fallback(serif: serif, fixed: fixed, bold: bold || lower.contains("bold"), italic: italic, size: size)
    }

    static func font(family: String, size: CGFloat, bold: Bool, italic: Bool) -> NSFont {
        _font(family: family, size: size, bold: bold, italic: italic)
            ?? _fallback(serif: false, fixed: false, bold: bold, italic: italic, size: size)
    }

    static func canDisplay(_ text: String, with font: NSFont) -> Bool {
        let units = Array(text.utf16)
        var glyphs = [CGGlyph](repeating: 0, count: units.count)
        return units.isEmpty || CTFontGetGlyphsForCharacters(font, units, &glyphs, units.count)
    }

    private static func _font(family: String, size: CGFloat, bold: Bool, italic: Bool) -> NSFont? {
        guard NSFontManager.shared.availableMembers(ofFontFamily: family) != nil else { return nil }
        var traits: NSFontTraitMask = []
        if bold { traits.insert(.boldFontMask) }
        if italic { traits.insert(.italicFontMask) }
        let manager = NSFontManager.shared
        return manager.font(withFamily: family, traits: traits, weight: bold ? 9 : 5, size: size)
            ?? manager.font(withFamily: family, traits: [], weight: 5, size: size)
    }

    private static func _fallback(serif: Bool, fixed: Bool, bold: Bool, italic: Bool, size: CGFloat) -> NSFont {
        let names = switch (serif, fixed) {
        case (_, true): ["CourierNewPSMT", "CourierNewPS-BoldMT", "CourierNewPS-ItalicMT", "CourierNewPS-BoldItalicMT"]
        case (true, _): ["TimesNewRomanPSMT", "TimesNewRomanPS-BoldMT", "TimesNewRomanPS-ItalicMT", "TimesNewRomanPS-BoldItalicMT"]
        default: ["Helvetica", "Helvetica-Bold", "Helvetica-Oblique", "Helvetica-BoldOblique"]
        }
        return NSFont(name: names[(bold ? 1 : 0) + (italic ? 2 : 0)], size: size) ?? .systemFont(ofSize: size)
    }

    private static func _spaced(_ name: String) -> String {
        var out = ""
        for (index, character) in name.enumerated() {
            if index > 0, character.isUppercase, let last = out.last, last.isLowercase { out.append(" ") }
            out.append(character)
        }
        return out
    }
}
