import CoreText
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
    let vertical: Bool
    private(set) lazy var extent = Self._extent(dict, base: base, widths: widths, store: store)
    private lazy var source: (data: Data, descriptor: CTFontDescriptor, font: CTFont)? = file
        .flatMap { try? store.decoded($0) }
        .flatMap { data in
            CTFontManagerCreateFontDescriptorFromData(data as CFData).map { (data, $0, CTFontCreateWithFontDescriptor($0, 1000, nil)) }
        }
    private lazy var program: CTFontDescriptor? = _program()
    private let dict: [String: PDFValue]
    private let base: String
    private let file: PDFValue?
    private let store: PDFObjects
    private let flags: Int
    private let widths: [UInt32: Double]
    private let defaultWidth: Double
    private let verticals: [UInt32: [Double]]
    private let defaultVertical: [Double]
    private let scale: Double
    private let unicodes: [UInt32: String]
    private let collection: [UInt32: String]
    private let encoding: [UInt32: String]
    private let names: [UInt32: String]
    private let codespace: [(lo: [UInt8], hi: [UInt8])]
    private let cids: [UInt32: UInt32]
    private let system: PlatformFont?

    init(_ dict: [String: PDFValue], store: PDFObjects) throws {
        let raw = store.resolve(dict["BaseFont"]).name ?? ""
        self.dict = dict
        base = raw
        name = FontResolver.unprefixed(raw)
        subtype = store.resolve(dict["Subtype"]).name ?? "Type1"
        let isType0 = subtype == "Type0"
        let descendant = Self._descendant(dict, store: store) ?? [:]
        let descriptor = store.dict((isType0 ? descendant : dict)["FontDescriptor"])
        scale = subtype == "Type3" ? (store.resolve(dict["FontMatrix"]).numbers?.first ?? 0.001) : 0.001
        let flags = store.resolve(descriptor["Flags"]).int ?? 0
        self.flags = flags | (store.resolve(descriptor["ItalicAngle"]).number ?? 0 != 0 ? FontResolver.italic : 0)
            | (store.resolve(descriptor["FontWeight"]).number ?? 0 >= 600 ? FontResolver.bold : 0)
        if subtype == "Type3", let box = store.resolve(dict["FontBBox"]).numbers, box.count == 4 {
            ascent = box[3] * scale * 1000
            descent = box[1] * scale * 1000
        } else {
            let top = store.resolve(descriptor["Ascent"]).number ?? 0
            let bottom = store.resolve(descriptor["Descent"]).number ?? 0
            ascent = top > 0 ? top : 800
            descent = bottom < 0 ? bottom : -200
        }
        file = descriptor["FontFile"] ?? descriptor["FontFile2"] ?? descriptor["FontFile3"]
        self.store = store
        var unicodes: [UInt32: String] = [:]
        var codespace: [(lo: [UInt8], hi: [UInt8])] = []
        if let map = try? store.decoded(dict["ToUnicode"]) {
            let parsed = CMap(map)
            unicodes = parsed.unicodes
            codespace = parsed.codespace
        }
        var cids: [UInt32: UInt32] = [:]
        var widths: [UInt32: Double] = [:]
        var mode = 0
        if isType0 {
            switch store.resolve(dict["Encoding"]) {
            case let .name(name) where name == "Identity-H" || name == "Identity-V":
                codespace = Self.identity
                mode = name == "Identity-V" ? 1 : 0
            case let encoding where encoding.dict != nil:
                let parsed = try CMap(store.decoded(encoding))
                codespace = parsed.codespace
                cids = parsed.cids
                mode = store.resolve(encoding["WMode"]).int ?? parsed.mode
            default:
                throw PDFFileReader.Unsupported()
            }
            let fallback = store.resolve(descendant["DW"]).number ?? 1000
            defaultWidth = fallback
            widths = Self._metrics(store.resolve(descendant["W"]).array ?? [], count: 1, store: store).mapValues { $0.first ?? fallback }
            encoding = [:]
            names = [:]
        } else {
            codespace = [([0], [0xFF])]
            defaultWidth = store.resolve(descriptor["MissingWidth"]).number ?? 0
            let first = store.resolve(dict["FirstChar"]).int ?? 0
            for (offset, width) in (store.resolve(dict["Widths"]).array ?? []).enumerated() {
                if let code = Self._code(first, offset) { widths[code] = store.resolve(width).number }
            }
            let value = store.resolve(dict["Encoding"])
            let names = Self._differences(value["Differences"], store: store)
            self.names = names
            encoding = Self._encoding(value, names: names, store: store, symbolic: flags & 4 != 0)
        }
        let ordering = store.resolve(store.dict(descendant["CIDSystemInfo"])["Ordering"]).text
        collection = isType0 && unicodes.isEmpty && ordering == "Japan1" ? Self.japan1 : [:]
        self.unicodes = unicodes
        self.codespace = codespace
        self.cids = cids
        self.widths = widths
        vertical = mode == 1
        verticals = vertical ? Self._metrics(store.resolve(descendant["W2"]).array ?? [], count: 3, store: store) : [:]
        let defaults = store.resolve(descendant["DW2"]).numbers ?? []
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
        _known(code) ?? (subtype == "Type0" ? "" : String(UnicodeScalar(UInt8(truncatingIfNeeded: code))))
    }

    private func _known(_ code: UInt32) -> String? {
        unicodes[code] ?? encoding[code] ?? collection[cids[code] ?? code]
    }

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

    struct Extent {
        let ascent: Double
        let descent: Double
        let scale: Double
    }

    private static func _descendant(_ dict: [String: PDFValue], store: PDFObjects) -> [String: PDFValue]? {
        store.resolve(dict["Subtype"]).name == "Type0" ? store.dict(store.resolve(dict["DescendantFonts"]).array?.first) : nil
    }

    private static func _extent(_ dict: [String: PDFValue], base: String, widths: [UInt32: Double], store: PDFObjects) -> Extent {
        let descendant = _descendant(dict, store: store)
        let builtin = descendant == nil ? Self.builtins[Self.substitutions[base.replacingOccurrences(of: " ", with: "")] ?? base] : nil
        var ascent = descendant == nil ? builtin.map { $0.ascent / 1000 } ?? 0.95 : 0
        var descent = descendant == nil ? builtin.map { $0.descent / 1000 } ?? -0.35 : 0
        var embedded = false
        if let descriptor = store.resolve((descendant ?? dict)["FontDescriptor"]).dict {
            if let value = store.resolve(descriptor["Ascent"]).number, value != 0 { ascent = value / 1000 }
            if let value = store.resolve(descriptor["Descent"]).number {
                if value != 0 { descent = value / 1000 }
                if descent > 0 { descent = -descent }
            }
            let box = store.resolve(descriptor["FontBBox"]).rect ?? .zero
            let (low, high) = (Double(box.minY) / 1000, Double(box.maxY) / 1000)
            if (ascent - descent > high - low || ascent == 0 && descent == 0) && high - low > 0 { (ascent, descent) = (high, low) }
            embedded = ["FontFile", "FontFile2", "FontFile3"].contains { descriptor[$0] != nil }
        }
        if let builtin, !embedded { (ascent, descent) = (builtin.ascent / 1000, builtin.descent / 1000) }
        let subtype = store.resolve(dict["Subtype"]).name
        return Extent(ascent: ascent, descent: descent, scale: subtype == "Type3" ? _type3(dict, widths: widths, store: store) : 1)
    }

    private static func _type3(_ dict: [String: PDFValue], widths: [UInt32: Double], store: PDFObjects) -> Double {
        let numbers = store.resolve(dict["FontMatrix"]).numbers ?? []
        let matrix = numbers.count >= 6 ? numbers : [1, 0, 0, 1, 0, 0]
        let missing = store.resolve(store.dict(dict["FontDescriptor"])["MissingWidth"]).number ?? 0
        let width = { (code: UInt32) in widths[code].map { $0 * matrix[0] } ?? missing / 1000 }
        let letters = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz")
        var names = Dictionary(uniqueKeysWithValues: (32 ... 126).map { code in
            let text = String(UnicodeScalar(UInt8(code)))
            return (UInt32(code), letters.contains(Character(text)) ? text : ".")
        })
        names.merge(_differences(store.resolve(dict["Encoding"])["Differences"], store: store)) { _, new in new }
        var (m, alpha, first): (UInt32?, UInt32?, UInt32?) = (nil, nil, nil)
        for code in names.keys.sorted() {
            let name = names[code] ?? ""
            if name == "m" { m = code }
            if alpha == nil, name.count == 1, letters.contains(name.first ?? " ") { alpha = code }
            if first == nil, width(code) > 0 { first = code }
        }
        var factor = 1.0
        if let m, width(m) > 0 {
            factor = width(m) / 0.6
        } else if let code = [alpha, first].compactMap(\.self).first(where: { width($0) > 0 }) {
            factor = 2 * width(code)
        }
        return matrix[0] != 0 ? factor * abs(matrix[3] / matrix[0]) : factor
    }

    private static let builtins: [String: (ascent: Double, descent: Double)] = [
        "Courier": (629, -157), "Courier-Bold": (629, -157), "Courier-BoldOblique": (629, -157), "Courier-Oblique": (629, -157),
        "Helvetica": (718, -207), "Helvetica-Bold": (718, -207), "Helvetica-BoldOblique": (718, -207), "Helvetica-Oblique": (718, -207),
        "Symbol": (1010, -293), "Times-Bold": (683, -217), "Times-BoldItalic": (683, -217), "Times-Italic": (683, -217),
        "Times-Roman": (683, -217), "ZapfDingbats": (820, -143)
    ]

    private static let substitutions: [String: String] = {
        let groups: [String: [String]] = [
            "Helvetica": ["Arial", "ArialMT"],
            "Helvetica-Bold": ["Arial,Bold", "Arial-Bold", "Arial-BoldMT", "Helvetica,Bold"],
            "Helvetica-BoldOblique": [
                "Arial,BoldItalic", "Arial-BoldItalic", "Arial-BoldItalicMT", "Helvetica,BoldItalic", "Helvetica-BoldItalic"
            ],
            "Helvetica-Oblique": ["Arial,Italic", "Arial-Italic", "Arial-ItalicMT", "Helvetica,Italic", "Helvetica-Italic"],
            "Courier": ["CourierNew", "CourierNewPSMT"],
            "Courier-Bold": ["Courier,Bold", "CourierNew,Bold", "CourierNew-Bold", "CourierNewPS-BoldMT"],
            "Courier-BoldOblique": ["Courier,BoldItalic", "CourierNew,BoldItalic", "CourierNew-BoldItalic", "CourierNewPS-BoldItalicMT"],
            "Courier-Oblique": ["Courier,Italic", "CourierNew,Italic", "CourierNew-Italic", "CourierNewPS-ItalicMT"],
            "Symbol": ["Symbol,Bold", "Symbol,BoldItalic", "Symbol,Italic"],
            "Times-Roman": ["TimesNewRoman", "TimesNewRomanPS", "TimesNewRomanPSMT"],
            "Times-Bold": [
                "TimesNewRoman,Bold", "TimesNewRoman-Bold", "TimesNewRomanPS-Bold", "TimesNewRomanPS-BoldMT", "TimesNewRomanPSMT,Bold"
            ],
            "Times-BoldItalic": [
                "TimesNewRoman,BoldItalic", "TimesNewRoman-BoldItalic", "TimesNewRomanPS-BoldItalic", "TimesNewRomanPS-BoldItalicMT",
                "TimesNewRomanPSMT,BoldItalic"
            ],
            "Times-Italic": [
                "TimesNewRoman,Italic", "TimesNewRoman-Italic", "TimesNewRomanPS-Italic", "TimesNewRomanPS-ItalicMT",
                "TimesNewRomanPSMT,Italic"
            ]
        ]
        return Dictionary(uniqueKeysWithValues: groups.flatMap { target, sources in sources.map { ($0, target) } })
    }()

    struct CMap {
        var unicodes: [UInt32: String] = [:]
        var codespace: [(lo: [UInt8], hi: [UInt8])] = []
        var cids: [UInt32: UInt32] = [:]
        var mode = 0

        init(_ data: Data) {
            var lexer = PDFLexer(data)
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
                        guard let value = ContentFont._code(cid, Int(code - lo)) else { break }
                        cids[code] = value
                    }
                }
            case "endcidchar":
                for pair in stride(from: 0, to: operands.count - 1, by: 2) {
                    if let code = operands[pair].data, let cid = operands[pair + 1].int.flatMap({ UInt32(exactly: $0) }) {
                        cids[Self._number(code)] = cid
                    }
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
                    for (offset, item) in list.prefix(Int(hi - lo) + 1).enumerated() {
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

    private static func _metrics(_ list: [PDFValue], count: Int, store: PDFObjects) -> [UInt32: [Double]] {
        var out: [UInt32: [Double]] = [:]
        var index = 0
        while index + 1 < list.count {
            guard let first = store.resolve(list[index]).int else { break }
            if let run = store.resolve(list[index + 1]).array {
                let values = run.map { store.resolve($0).number ?? 0 }
                for offset in stride(from: 0, to: values.count - count + 1, by: count) {
                    if let cid = _code(first, offset / count) { out[cid] = Array(values[offset ..< offset + count]) }
                }
                index += 2
            } else if index + 1 + count < list.count, let last = store.resolve(list[index + 1]).int {
                let values = list[index + 2 ..< index + 2 + count].compactMap { store.resolve($0).number }
                guard values.count == count else { break }
                if let low = UInt32(exactly: first), let high = UInt32(exactly: last), high >= low, high - low < 65536 {
                    for cid in low ... high {
                        out[cid] = values
                    }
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

    private static func _code(_ base: Int, _ offset: Int) -> UInt32? {
        let (sum, overflow) = base.addingReportingOverflow(offset)
        return overflow ? nil : UInt32(exactly: sum)
    }

    private static func _differences(_ value: PDFValue?, store: PDFObjects) -> [UInt32: String] {
        var out: [UInt32: String] = [:]
        var code: UInt32?
        for item in store.resolve(value).array ?? [] {
            if let number = store.resolve(item).int {
                code = UInt32(exactly: number)
            } else if let name = store.resolve(item).name, let current = code, current <= 255 {
                out[current] = name
                code = current + 1
            }
        }
        return out
    }

    private static func _encoding(_ value: PDFValue, names: [UInt32: String], store: PDFObjects, symbolic: Bool) -> [UInt32: String] {
        let base = value.name ?? store.resolve(value["BaseEncoding"]).name ?? (symbolic ? "" : "StandardEncoding")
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
        for (code, name) in names {
            if let text = GlyphNames.unicode(name) { out[code] = text }
        }
        return out
    }
}

extension ContentFont {
    func embedded(size: CGFloat) -> CTFont? {
        program.map { CTFontCreateWithFontDescriptor($0, size, nil) }
    }

    func fallback(size: CGFloat) -> PlatformFont {
        let family = source.map { CTFontCopyFamilyName($0.font) as String }
        let style = flags | (source.map { FontResolver.flags(of: $0.font) } ?? 0)
        return FontResolver.font(named: name, size: size, flags: style, family: family) ?? .systemFont(ofSize: size)
    }

    var reason: FontSubstitution.Reason {
        guard let font = embedded(size: 12) else { return .unavailable }
        return (CTFontCopyCharacterSet(font) as CharacterSet).isEmpty ? .unmapped : .missing
    }

    private func _program() -> CTFontDescriptor? {
        guard let source else { return nil }
        let glyphs = _glyphs(source.data, font: source.font)
        let agrees = glyphs.allSatisfy { scalar, glyph in
            var units = Array(String(Character(Unicode.Scalar(scalar) ?? " ")).utf16)
            var found = [CGGlyph](repeating: 0, count: units.count)
            return CTFontGetGlyphsForCharacters(source.font, &units, &found, units.count) && found.first == glyph
        }
        let keyed = FontProgram.cids(source.data)?.contains { $0.key != $0.value } == true
        let mapped = agrees && !keyed ? nil : FontProgram.mapped(source.data, glyphs: glyphs, font: source.font, name: name)
        let descriptor = mapped.flatMap { CTFontManagerCreateFontDescriptorFromData($0 as CFData) } ?? source.descriptor
        let cascade = CTFontDescriptorCreateWithNameAndSize(fallback(size: 12).fontName as CFString, 0)
        return CTFontDescriptorCreateCopyWithAttributes(descriptor, [kCTFontCascadeListAttribute: [cascade]] as CFDictionary)
    }

    private func _glyphs(_ data: Data, font: CTFont) -> [UInt32: CGGlyph] {
        let keys = cids.isEmpty ? Array(widths.keys) : Array(cids.keys)
        let codes: Set<UInt32> = subtype == "Type0" ? Set(unicodes.keys).union(keys) : Set(0 ... 255)
        let glyph = _glyph(data, font: font)
        let count = CTFontGetGlyphCount(font)
        var out: [UInt32: CGGlyph] = [:]
        for code in codes {
            guard let scalars = _known(code)?.unicodeScalars, scalars.count == 1, let scalar = scalars.first,
                  let id = glyph(code, scalar), id > 0, id < count else { continue }
            out[scalar.value] = CGGlyph(id)
        }
        return out
    }

    private func _glyph(_ data: Data, font: CTFont) -> (UInt32, Unicode.Scalar) -> Int? {
        let names = self.names
        let named = { (code: UInt32, scalar: Unicode.Scalar) -> Int? in
            ([names[code]].compactMap(\.self) + GlyphNames.names(scalar)).lazy
                .map { Int(CTFontGetGlyphWithName(font, $0 as CFString)) }.first { $0 > 0 }
        }
        guard let descendant = Self._descendant(dict, store: store) else {
            guard store.dict(dict["FontDescriptor"])["FontFile2"] != nil else { return named }
            let tables = FontProgram.cmaps(data)
            let encoding = self.encoding
            let encoded = ["WinAnsiEncoding", "MacRomanEncoding"].contains(store.resolve(dict["Encoding"]).name ?? "") || flags & 32 != 0
            return { code, scalar in
                let text = encoding[code].flatMap { $0.unicodeScalars.count == 1 ? $0.unicodeScalars.first : nil }
                let roman = text.flatMap { String($0).data(using: .macOSRoman) }.flatMap { $0.count == 1 ? UInt32($0[0]) : nil }
                let byName = encoded ? text.flatMap { tables[0x30001]?[$0.value] } ?? roman.flatMap { tables[0x10000]?[$0] } : nil
                return byName ?? [code, 0xF000 | code, 0xF100 | code, 0xF200 | code].lazy.compactMap { tables[0x30000]?[$0] }.first
                    ?? tables[0x10000]?[code] ?? named(code, scalar)
            }
        }
        let gids: (Int) -> Int?
        if store.resolve(descendant["Subtype"]).name == "CIDFontType2" {
            let map = (try? store.decoded(descendant["CIDToGIDMap"])).map { [UInt8]($0) }
            gids = { cid in map.map { 2 * cid + 1 < $0.count ? Int($0[2 * cid]) << 8 | Int($0[2 * cid + 1]) : nil } ?? cid }
        } else {
            let charset = FontProgram.cids(data)
            gids = { cid in charset.map { $0[cid] } ?? cid }
        }
        let cids = self.cids
        return { code, _ in gids(Int(cids[code] ?? code)) }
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

    private static let inverse: [String: String] = {
        var out: [String: String] = [:]
        for (name, text) in table where out[text] == nil || name.count < out[text]?.count ?? 0 {
            out[text] = name
        }
        return out
    }()

    static func names(_ scalar: Unicode.Scalar) -> [String] {
        let hex = String(format: "%04X", scalar.value)
        return [inverse[String(scalar)]].compactMap(\.self) + ["uni\(hex)", "u\(hex)"]
    }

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
