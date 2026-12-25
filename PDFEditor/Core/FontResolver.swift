import CoreText
#if os(macOS)
import AppKit
#else
import UIKit
#endif

enum FontResolver {
    static let fixed = 1
    static let serif = 2
    static let script = 8
    static let italic = 64
    static let bold = 1 << 18

    private static let table = [
        "Times-Roman": "TimesNewRomanPSMT", "Times-Bold": "TimesNewRomanPS-BoldMT", "Times-Italic": "TimesNewRomanPS-ItalicMT",
        "Times-BoldItalic": "TimesNewRomanPS-BoldItalicMT", "Tahoma": "Helvetica", "Tahoma,Bold": "Helvetica-Bold", "PTSans": "Helvetica",
        "Webdings": "Helvetica", "ComicSansMS": "MarkerFelt-Thin", "ComicSansMS,Bold": "MarkerFelt-Thin",
        "BrushScriptMT,Italic": "MarkerFelt-Thin", "HiraKakuPro-W3": "HiraKakuProN-W3", "ZapfDingbats": "ZapfDingbatsITC"
    ]

    private static let serifs: [CTFontStylisticClass] = [
        .classOldStyleSerifs, .classTransitionalSerifs, .classModernSerifs, .classClarendonSerifs, .classSlabSerifs, .classFreeformSerifs
    ]

    static func unprefixed(_ raw: String) -> String {
        raw.count > 7 && raw.dropFirst(6).first == "+" ? String(raw.dropFirst(7)) : raw
    }

    static func font(named raw: String, size: CGFloat, rollback: Bool = true, flags: Int = 0, family: String? = nil) -> PlatformFont? {
        let name = unprefixed(raw)
        if let font = PlatformFont(name: name, size: size) { return font }
        if let mapped = table[name], let font = PlatformFont(name: mapped, size: size) { return font }
        let parts = name.split(whereSeparator: { " -,".contains($0) }).map(String.init)
        let traits = parts.dropFirst().joined().lowercased()
        let bold = flags & Self.bold != 0 || traits.contains("bold") || traits.contains("black") || traits.contains("heavy")
        let italic = flags & Self.italic != 0 || traits.contains("italic") || traits.contains("oblique")
        let families = parts.first.map { [$0, _spaced($0), $0.replacingOccurrences(of: "MT", with: "")] } ?? []
        for candidate in families + [family].compactMap(\.self) {
            if let font = _font(family: candidate, size: size, bold: bold, italic: italic) { return font }
        }
        guard rollback else { return nil }
        let lower = name.lowercased()
        let serif = flags & Self.serif != 0 || lower.contains("times") || lower.contains("serif") && !lower.contains("sans")
            || lower.contains("georgia")
        let fixed = flags & Self.fixed != 0 || lower.contains("courier") || lower.contains("mono")
        return _fallback(serif: serif, fixed: fixed, bold: bold || lower.contains("bold"), italic: italic, size: size)
    }

    static func flags(of font: CTFont) -> Int {
        let traits = CTFontGetSymbolicTraits(font)
        let style = traits.rawValue & CTFontSymbolicTraits.traitClassMask.rawValue
        return (traits.contains(.traitMonoSpace) ? fixed : 0) | (serifs.contains { $0.rawValue == style } ? serif : 0)
            | (style == CTFontStylisticClass.classScripts.rawValue ? script : 0) | (traits.contains(.traitItalic) ? italic : 0)
            | (traits.contains(.traitBold) ? bold : 0)
    }

    static func canDisplay(_ text: String, with font: PlatformFont) -> Bool {
        let visible = String(String.UnicodeScalarView(text.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }))
        let units = Array((visible.isEmpty ? text : visible).utf16)
        var glyphs = [CGGlyph](repeating: 0, count: units.count)
        return units.isEmpty || CTFontGetGlyphsForCharacters(font, units, &glyphs, units.count)
    }

    private static func _font(family: String, size: CGFloat, bold: Bool, italic: Bool) -> PlatformFont? {
        guard PlatformFont.hasFamily(family) else { return nil }
        return PlatformFont.member(of: family, size: size, bold: bold, italic: italic, weight: bold ? 9 : 5)
            ?? PlatformFont.member(of: family, size: size)
    }

    private static func _fallback(serif: Bool, fixed: Bool, bold: Bool, italic: Bool, size: CGFloat) -> PlatformFont {
        let names = switch (serif, fixed) {
        case (_, true): ["CourierNewPSMT", "CourierNewPS-BoldMT", "CourierNewPS-ItalicMT", "CourierNewPS-BoldItalicMT"]
        case (true, _): ["TimesNewRomanPSMT", "TimesNewRomanPS-BoldMT", "TimesNewRomanPS-ItalicMT", "TimesNewRomanPS-BoldItalicMT"]
        default: ["Helvetica", "Helvetica-Bold", "Helvetica-Oblique", "Helvetica-BoldOblique"]
        }
        return PlatformFont(name: names[(bold ? 1 : 0) + (italic ? 2 : 0)], size: size) ?? .systemFont(ofSize: size)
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

struct FontSubstitution: Hashable {
    enum Reason {
        case unmapped, missing, unavailable

        var title: String {
            switch self {
            case .unmapped: String(localized: "Embedded subset has no character map")
            case .missing: String(localized: "Font lacks glyphs for this text")
            case .unavailable: String(localized: "Font is not embedded or installed")
            }
        }
    }

    let font: String
    let substitute: String
    let reason: Reason

    static func found(in text: NSAttributedString, fonts: [ContentFont]) -> [FontSubstitution] {
        var seen = Set<ObjectIdentifier>()
        let fonts = fonts.filter { seen.insert(ObjectIdentifier($0)).inserted }
        var out: [FontSubstitution] = []
        text.enumerateAttribute(.font, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            let part = (text.string as NSString).substring(with: range)
            guard let used = value as? PlatformFont, !part.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            for font in fonts {
                let own = [
                    FontResolver.font(named: font.name, size: used.pointSize, rollback: false),
                    font.embedded(size: used.pointSize).map { $0 as PlatformFont }
                ]
                if own.contains(where: { $0?.fontName == used.fontName }) {
                    if let name = _cascade(part, from: used) { out.append(FontSubstitution(font: font.name, substitute: name, reason: .missing)) }
                    return
                }
                if font.fallback(size: used.pointSize).fontName == used.fontName {
                    out.append(FontSubstitution(font: font.name, substitute: used.fontName, reason: font.reason))
                    return
                }
            }
        }
        var unique = Set<FontSubstitution>()
        return out.filter { unique.insert($0).inserted }
    }

    static func found(in text: NSAttributedString, requested: String) -> [FontSubstitution] {
        let name = FontResolver.unprefixed(requested)
        var out: [FontSubstitution] = []
        text.enumerateAttribute(.font, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let used = value as? PlatformFont else { return }
            if used.fontName != name {
                out.append(FontSubstitution(font: name, substitute: used.fontName, reason: .unavailable))
            } else if let shown = _cascade((text.string as NSString).substring(with: range), from: used) {
                out.append(FontSubstitution(font: name, substitute: shown, reason: .missing))
            }
        }
        var unique = Set<FontSubstitution>()
        return out.filter { unique.insert($0).inserted }
    }

    private static func _cascade(_ part: String, from used: PlatformFont) -> String? {
        guard !FontResolver.canDisplay(part, with: used) else { return nil }
        let missing = part.unicodeScalars.map(String.init).first {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !FontResolver.canDisplay($0, with: used)
        }
        let shown = missing.map { CTFontCreateForString(used, $0 as CFString, CFRange(location: 0, length: $0.utf16.count)) }
        return shown.map { CTFontCopyPostScriptName($0) as String } ?? used.fontName
    }
}
