import AppKit
import Foundation

final class ContentFont {
    struct Code {
        let value: UInt32
        let offset: Int
        let length: Int
    }

    let name: String
    let subtype: String
    let ascent: Double
    let descent: Double
    let isBold: Bool
    let isItalic: Bool
    let vertical: Bool
    let program: Data?
    private let widths: [UInt32: Double]
    private let defaultWidth: Double
    private let verticals: [UInt32: [Double]]
    private let defaultVertical: [Double]
    private let scale: Double
    private let unicodes: [UInt32: String]
    private let collection: [UInt32: String]
    private let encoding: [UInt32: String]
    private let codespace: [(lo: [UInt8], hi: [UInt8])]
    private let cids: [UInt32: UInt32]
    private let system: NSFont?

    init(_ dict: [String: PDFValue], reader: PDFFileReader) throws {
        let raw = reader.resolve(dict["BaseFont"]).name ?? ""
        name = raw.count > 7 && raw.dropFirst(6).first == "+" ? String(raw.dropFirst(7)) : raw
        subtype = reader.resolve(dict["Subtype"]).name ?? "Type1"
        let isType0 = subtype == "Type0"
        let descendant = isType0 ? reader.dict(reader.resolve(dict["DescendantFonts"]).array?.first) : [:]
        let descriptor = reader.dict((isType0 ? descendant : dict)["FontDescriptor"])
        scale = subtype == "Type3" ? (reader.resolve(dict["FontMatrix"]).numbers?.first ?? 0.001) : 0.001
        let flags = reader.resolve(descriptor["Flags"]).int ?? 0
        let lower = name.lowercased()
        isBold = flags & (1 << 18) != 0 || (reader.resolve(descriptor["FontWeight"]).number ?? 400) >= 600 || lower.contains("bold")
            || lower.contains("black") || lower.contains("heavy")
        isItalic = flags & (1 << 6) != 0 || lower.contains("italic") || lower.contains("oblique")
        if subtype == "Type3", let box = reader.resolve(dict["FontBBox"]).numbers, box.count == 4 {
            ascent = box[3] * scale * 1000
            descent = box[1] * scale * 1000
        } else {
            let top = reader.resolve(descriptor["Ascent"]).number ?? 0
            let bottom = reader.resolve(descriptor["Descent"]).number ?? 0
            ascent = top > 0 ? top : 800
            descent = bottom < 0 ? bottom : -200
        }
        let file = descriptor["FontFile2"] ?? descriptor["FontFile3"]
        program = file.flatMap { try? reader.decoded($0) }
        var unicodes: [UInt32: String] = [:]
        var codespace: [(lo: [UInt8], hi: [UInt8])] = []
        if let map = try? reader.decoded(dict["ToUnicode"]) {
            let parsed = CMap(map)
            unicodes = parsed.unicodes
            codespace = parsed.codespace
        }
        var cids: [UInt32: UInt32] = [:]
        var widths: [UInt32: Double] = [:]
        var mode = 0
        if isType0 {
            switch reader.resolve(dict["Encoding"]) {
            case let .name(name) where name == "Identity-H" || name == "Identity-V":
                codespace = Self.identity
                mode = name == "Identity-V" ? 1 : 0
            case let encoding where encoding.dict != nil:
                let parsed = try CMap(reader.decoded(encoding))
                codespace = parsed.codespace
                cids = parsed.cids
                mode = reader.resolve(encoding["WMode"]).int ?? parsed.mode
            default:
                throw PDFFileReader.Unsupported()
            }
            let fallback = reader.resolve(descendant["DW"]).number ?? 1000
            defaultWidth = fallback
            widths = Self._metrics(reader.resolve(descendant["W"]).array ?? [], count: 1, reader: reader).mapValues { $0.first ?? fallback }
            encoding = [:]
        } else {
            codespace = [([0], [0xFF])]
            defaultWidth = reader.resolve(descriptor["MissingWidth"]).number ?? 0
            let first = reader.resolve(dict["FirstChar"]).int ?? 0
            for (offset, width) in (reader.resolve(dict["Widths"]).array ?? []).enumerated() {
                widths[UInt32(first + offset)] = reader.resolve(width).number
            }
            encoding = Self._encoding(reader.resolve(dict["Encoding"]), reader: reader, symbolic: flags & 4 != 0)
        }
        let ordering = reader.resolve(reader.dict(descendant["CIDSystemInfo"])["Ordering"]).text
        collection = isType0 && unicodes.isEmpty && ordering == "Japan1" ? Self.japan1 : [:]
        self.unicodes = unicodes
        self.codespace = codespace
        self.cids = cids
        self.widths = widths
        vertical = mode == 1
        verticals = vertical ? Self._metrics(reader.resolve(descendant["W2"]).array ?? [], count: 3, reader: reader) : [:]
        let defaults = reader.resolve(descendant["DW2"]).numbers ?? []
        defaultVertical = defaults.count == 2 ? defaults : [880, -1000]
        system = widths.isEmpty ? FontResolver.font(named: name, size: 1000) : nil
    }

    func codes(_ data: Data) -> [Code] {
        let bytes = [UInt8](data)
        var out: [Code] = []
        var index = 0
        while index < bytes.count {
            var length = codespace.map(\.lo.count).min() ?? 1
            for range in codespace where index + range.lo.count <= bytes.count {
                let slice = bytes[index ..< index + range.lo.count]
                if zip(slice, zip(range.lo, range.hi)).allSatisfy({ $0 >= $1.0 && $0 <= $1.1 }) {
                    length = range.lo.count
                    break
                }
            }
            length = min(length, bytes.count - index)
            let value = bytes[index ..< index + length].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
            out.append(Code(value: value, offset: index, length: length))
            index += length
        }
        return out
    }

    func width(_ code: UInt32) -> Double {
        let cid = cids[code] ?? code
        if let width = widths[cid] { return width * scale }
        if let system, let character = text(code).utf16.first {
            var glyph = CGGlyph()
            var unit = character
            if CTFontGetGlyphsForCharacters(system, &unit, &glyph, 1) {
                var advance = CGSize.zero
                CTFontGetAdvancesForGlyphs(system, .horizontal, &glyph, &advance, 1)
                return advance.width / 1000
            }
        }
        return defaultWidth * scale
    }

    func displacement(_ code: UInt32) -> (advance: Double, vx: Double, vy: Double) {
        if let metrics = verticals[cids[code] ?? code], metrics.count == 3 {
            return (metrics[0] * scale, metrics[1] * scale, metrics[2] * scale)
        }
        return (defaultVertical[1] * scale, width(code) / 2, defaultVertical[0] * scale)
    }

    func text(_ code: UInt32) -> String {
        unicodes[code] ?? encoding[code] ?? collection[cids[code] ?? code]
            ?? (subtype == "Type0" ? "" : String(UnicodeScalar(UInt8(truncatingIfNeeded: code))))
    }

    /// hiragino glyph ids are adobe-japan1 cids
    private static let japan1: [UInt32: String] = {
        let font = CTFontCreateWithName("HiraginoSans-W3" as CFString, 12, nil)
        guard CTFontCopyPostScriptName(font) as String == "HiraginoSans-W3" else { return [:] }
        var out: [UInt32: String] = [:]
        for range in [0x20 ... 0x7E, 0x3000 ... 0x30FF, 0x4E00 ... 0x9FFF, 0xA0 ... 0xD7FF, 0xE000 ... 0xFFFD] {
            let units = range.map { UniChar($0) }
            var glyphs = [CGGlyph](repeating: 0, count: units.count)
            CTFontGetGlyphsForCharacters(font, units, &glyphs, units.count)
            for (unit, glyph) in zip(units, glyphs) where glyph != 0 && out[UInt32(glyph)] == nil {
                out[UInt32(glyph)] = String(utf16CodeUnits: [unit], count: 1)
            }
        }
        return out
    }()

    private static let identity: [(lo: [UInt8], hi: [UInt8])] = [([0, 0], [0xFF, 0xFF])]

    struct CMap {
        var unicodes: [UInt32: String] = [:]
        var codespace: [(lo: [UInt8], hi: [UInt8])] = []
        var cids: [UInt32: UInt32] = [:]
        var mode = 0

        init(_ data: Data) {
            var lexer = PDFLexer([UInt8](data))
            var operands: [PDFValue] = []
            while let (token, _) = try? lexer.next() {
                guard case let .keyword(word) = token else {
                    if let value = try? lexer.value(from: token) { operands.append(value) }
                    continue
                }
                _apply(word, operands)
                operands = []
            }
        }

        private mutating func _apply(_ word: String, _ operands: [PDFValue]) {
            switch word {
            case "endcodespacerange":
                for pair in stride(from: 0, to: operands.count - 1, by: 2) {
                    if let lo = operands[pair].data, let hi = operands[pair + 1].data { codespace.append(([UInt8](lo), [UInt8](hi))) }
                }
            case "endbfchar":
                for pair in stride(from: 0, to: operands.count - 1, by: 2) {
                    if let code = operands[pair].data, let target = operands[pair + 1].data {
                        unicodes[Self._number(code)] = ContentFont._utf16(target)
                    }
                }
            case "endbfrange":
                _ranges(operands)
            case "endcidrange":
                for triple in stride(from: 0, to: operands.count - 2, by: 3) {
                    guard let lo = operands[triple].data.map(Self._number), let hi = operands[triple + 1].data.map(Self._number),
                          let cid = operands[triple + 2].int, hi >= lo, hi - lo < 65536 else { continue }
                    for code in lo ... hi {
                        cids[code] = UInt32(cid) + code - lo
                    }
                }
            case "endcidchar":
                for pair in stride(from: 0, to: operands.count - 1, by: 2) {
                    if let code = operands[pair].data, let cid = operands[pair + 1].int { cids[Self._number(code)] = UInt32(cid) }
                }
            case "def" where operands.count == 2 && operands[0] == .name("WMode"):
                mode = operands[1].int ?? 0
            case "usecmap" where codespace.isEmpty && (operands.last == .name("Identity-H") || operands.last == .name("Identity-V")):
                codespace = ContentFont.identity
            default:
                break
            }
        }

        private mutating func _ranges(_ operands: [PDFValue]) {
            for triple in stride(from: 0, to: operands.count - 2, by: 3) {
                guard let lo = operands[triple].data.map(Self._number), let hi = operands[triple + 1].data.map(Self._number), hi >= lo,
                      hi - lo < 65536 else { continue }
                if let list = operands[triple + 2].array {
                    for (offset, item) in list.enumerated() where lo + UInt32(offset) <= hi {
                        if let target = item.data { unicodes[lo + UInt32(offset)] = ContentFont._utf16(target) }
                    }
                } else if var target = operands[triple + 2].data, !target.isEmpty {
                    for code in lo ... hi {
                        unicodes[code] = ContentFont._utf16(target)
                        target[target.count - 1] &+= 1
                    }
                }
            }
        }

        private static func _number(_ data: Data) -> UInt32 {
            data.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        }
    }

    private static func _metrics(_ list: [PDFValue], count: Int, reader: PDFFileReader) -> [UInt32: [Double]] {
        var out: [UInt32: [Double]] = [:]
        var index = 0
        while index + 1 < list.count {
            guard let first = reader.resolve(list[index]).int else { break }
            if let run = reader.resolve(list[index + 1]).array {
                let values = run.map { reader.resolve($0).number ?? 0 }
                for offset in stride(from: 0, to: values.count - count + 1, by: count) {
                    out[UInt32(first + offset / count)] = Array(values[offset ..< offset + count])
                }
                index += 2
            } else if index + 1 + count < list.count, let last = reader.resolve(list[index + 1]).int, last >= first, last - first < 65536 {
                let values = list[index + 2 ..< index + 2 + count].compactMap { reader.resolve($0).number }
                guard values.count == count else { break }
                for cid in first ... last {
                    out[UInt32(cid)] = values
                }
                index += 2 + count
            } else {
                break
            }
        }
        return out
    }

    private static func _utf16(_ data: Data) -> String {
        String(data: data, encoding: .utf16BigEndian) ?? ""
    }

    private static func _encoding(_ value: PDFValue, reader: PDFFileReader, symbolic: Bool) -> [UInt32: String] {
        let base = value.name ?? reader.resolve(value["BaseEncoding"]).name ?? (symbolic ? "" : "StandardEncoding")
        let table: String.Encoding? = switch base {
        case "WinAnsiEncoding": .windowsCP1252
        case "MacRomanEncoding": .macOSRoman
        case "StandardEncoding", "PDFDocEncoding": .ascii
        default: nil
        }
        var out: [UInt32: String] = [:]
        if let table {
            for code in 32 ... 255 {
                if let text = String(bytes: [UInt8(code)], encoding: table) { out[UInt32(code)] = text }
            }
            if base == "StandardEncoding" {
                out[0x27] = "\u{2019}"
                out[0x60] = "\u{2018}"
            }
        }
        var code: UInt32 = 0
        for item in reader.resolve(value["Differences"]).array ?? [] {
            if let number = item.int {
                code = UInt32(max(0, number))
            } else if let glyph = item.name {
                if let text = GlyphNames.unicode(glyph) { out[code] = text }
                code += 1
            }
        }
        return out
    }
}

enum GlyphNames {
    private static let latin = """
    space exclam quotedbl numbersign dollar percent ampersand quotesingle parenleft parenright asterisk plus comma hyphen period slash \
    zero one two three four five six seven eight nine colon semicolon less equal greater question at \
    A B C D E F G H I J K L M N O P Q R S T U V W X Y Z bracketleft backslash bracketright asciicircum underscore grave \
    a b c d e f g h i j k l m n o p q r s t u v w x y z braceleft bar braceright asciitilde .notdef \
    Euro .notdef quotesinglbase florin quotedblbase ellipsis dagger daggerdbl circumflex perthousand Scaron guilsinglleft OE .notdef \
    Zcaron .notdef .notdef quoteleft quoteright quotedblleft quotedblright bullet endash emdash tilde trademark scaron guilsinglright \
    oe .notdef zcaron Ydieresis nbspace exclamdown cent sterling currency yen brokenbar section dieresis copyright ordfeminine \
    guillemotleft logicalnot sfthyphen registered macron degree plusminus twosuperior threesuperior acute mu paragraph periodcentered \
    cedilla onesuperior ordmasculine guillemotright onequarter onehalf threequarters questiondown Agrave Aacute Acircumflex Atilde \
    Adieresis Aring AE Ccedilla Egrave Eacute Ecircumflex Edieresis Igrave Iacute Icircumflex Idieresis Eth Ntilde Ograve Oacute \
    Ocircumflex Otilde Odieresis multiply Oslash Ugrave Uacute Ucircumflex Udieresis Yacute Thorn germandbls agrave aacute \
    acircumflex atilde adieresis aring ae ccedilla egrave eacute ecircumflex edieresis igrave iacute icircumflex idieresis eth \
    ntilde ograve oacute ocircumflex otilde odieresis divide oslash ugrave uacute ucircumflex udieresis yacute thorn ydieresis
    """

    private static let table: [String: String] = {
        var out = [
            "fi": "fi",
            "fl": "fl",
            "ff": "ff",
            "ffi": "ffi",
            "ffl": "ffl",
            "minus": "\u{2212}",
            "dotlessi": "\u{131}",
            "Lslash": "\u{141}",
            "lslash": "\u{142}",
            "fraction": "\u{2044}",
            "space": " ",
            "hyphen": "-"
        ]
        for (offset, name) in latin.split(separator: " ").enumerated() where out[String(name)] == nil {
            if let text = String(bytes: [UInt8(32 + offset)], encoding: .windowsCP1252) { out[String(name)] = text }
        }
        return out
    }()

    static func unicode(_ name: String) -> String? {
        if let text = table[name] { return text }
        let base = name.split(separator: ".").first.map(String.init) ?? name
        if base != name { return unicode(base) }
        if base.contains("_") { return base.split(separator: "_").compactMap { unicode(String($0)) }.joined() }
        if base.hasPrefix("uni"), base.count >= 7 {
            let hex = Array(base.dropFirst(3))
            let scalars = stride(from: 0, to: hex.count - 3, by: 4)
                .compactMap { UInt32(String(hex[$0 ..< $0 + 4]), radix: 16).flatMap(UnicodeScalar.init) }
            return scalars.isEmpty ? nil : String(String.UnicodeScalarView(scalars))
        }
        if base.hasPrefix("u"), (5 ... 7).contains(base.count), let value = UInt32(base.dropFirst(), radix: 16),
           let scalar = UnicodeScalar(value)
        {
            return String(scalar)
        }
        return nil
    }
}
