import AppKit
import PDFKit
import SwiftUI

extension PDFAnnotationKey {
    static let richText = PDFAnnotationKey(rawValue: "/RC")
}

enum RichText {
    static func xhtml(_ text: NSAttributedString) -> String {
        let string = text.string as NSString
        let first = text.length > 0 ? text.attributes(at: 0, effectiveRange: nil) : [:]
        let base = first.filter { $0.key != .underlineStyle && $0.key != .strikethroughStyle }
        let body = XMLElement(name: "body")
        body.namespaces = [
            _node(.namespace, "", "http://www.w3.org/1999/xhtml"),
            _node(.namespace, "xfa", "http://www.xfa.org/schema/xfa-data/1.0/")
        ]
        body.addAttribute(_node(.attribute, "style", css(base)))
        var location = 0
        for line in text.string.components(separatedBy: "\n") {
            let range = NSRange(location: location, length: (line as NSString).length)
            let attrs = text.length > 0 ? text.attributes(at: min(location, text.length - 1), effectiveRange: nil) : first
            let align = TextAlign((attrs[.paragraphStyle] as? NSParagraphStyle)?.alignment ?? .left)
            let paragraph = XMLElement(name: "p")
            paragraph.addAttribute(_node(.attribute, "dir", "ltr"))
            if align != .left { paragraph.addAttribute(_node(.attribute, "style", "text-align:" + align.rawValue)) }
            if range.length > 0 {
                text.enumerateAttributes(in: range) { attrs, run, _ in
                    let span = XMLElement(name: "span", stringValue: string.substring(with: run))
                    span.addAttribute(_node(.attribute, "style", css(attrs)))
                    paragraph.addChild(span)
                }
            }
            body.addChild(paragraph)
            location += range.length + 1
        }
        return "<?xml version=\"1.0\"?>" + body.xmlString
    }

    private static func _node(_ kind: XMLNode.Kind, _ name: String, _ value: String) -> XMLNode {
        let node = XMLNode(kind: kind)
        node.name = name
        node.stringValue = value
        return node
    }

    static func css(_ attrs: TextAttributes) -> String {
        var parts: [String] = []
        let decorations = [
            flag(attrs[.underlineStyle]) ? "underline" : nil,
            flag(attrs[.strikethroughStyle]) ? "line-through" : nil
        ].compactMap(\.self)
        if !decorations.isEmpty { parts.append("text-decoration:" + decorations.joined(separator: " ")) }
        if let color = attrs[.foregroundColor] as? NSColor { parts.append("color:" + RGBA(color).hex) }
        let font = attrs[.font] as? NSFont ?? NSFont.standard
        let traits = font.fontDescriptor.symbolicTraits
        parts.append("font-weight:" + (traits.contains(.bold) ? "bold" : "normal"))
        parts.append("font-style:" + (traits.contains(.italic) ? "italic" : "normal"))
        parts.append("font-family:" + (font.familyName ?? font.fontName))
        parts.append(String(format: "font-size:%.1fpt", font.pointSize))
        return parts.joined(separator: ";")
    }

    static func read(_ xhtml: String, base: TextAttributes) -> NSAttributedString? {
        let reader = _Reader(base: base)
        let parser = XMLParser(data: Data(xhtml.utf8))
        parser.delegate = reader
        guard parser.parse() else { return nil }
        let out = reader.out
        if out.string.hasSuffix("\n") { out.deleteCharacters(in: NSRange(location: out.length - 1, length: 1)) }
        return out
    }

    static func apply(_ css: String, to attrs: inout TextAttributes) {
        var font = attrs[.font] as? NSFont ?? NSFont.standard
        for part in css.split(separator: ";") {
            let pair = part.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard pair.count == 2, !pair[1].isEmpty else { continue }
            let value = pair[1]
            switch pair[0].lowercased() {
            case "font": font = _shorthand(value, font)
            case "font-family": font = _family(value, font)
            case "font-size": font = _size(value).map { NSFontManager.shared.convert(font, toSize: $0) } ?? font
            case "font-weight": font = font.with(.boldFontMask, ["bold", "bolder"].contains(value.lowercased()) || (Int(value) ?? 0) >= 600)
            case "font-style": font = font.with(.italicFontMask, ["italic", "oblique"].contains(value.lowercased()))
            case "color": attrs[.foregroundColor] = _color(value) ?? attrs[.foregroundColor]
            case "text-decoration":
                let tokens = value.lowercased().split(separator: " ")
                attrs[.underlineStyle] = tokens.contains("underline") ? NSUnderlineStyle.single.rawValue : nil
                attrs[.strikethroughStyle] = tokens.contains("line-through") ? NSUnderlineStyle.single.rawValue : nil
            case "text-align": attrs[.paragraphStyle] = paragraph(TextAlign(css: value), in: attrs)
            default: break
            }
        }
        attrs[.font] = font
    }

    static func paragraph(_ align: TextAlign, in attrs: TextAttributes) -> NSParagraphStyle {
        (attrs[.paragraphStyle] as? NSParagraphStyle ?? .default).aligned(align.ns)
    }

    static func flag(_ value: Any?) -> Bool {
        ((value as? NSNumber)?.intValue ?? 0) != 0
    }

    private static let _generic = ["sans-serif": "Helvetica", "serif": "Times", "monospace": "Courier"]

    private static func _family(_ value: String, _ font: NSFont) -> NSFont {
        let manager = NSFontManager.shared
        for item in value.split(separator: ",") {
            let name = item.trimmingCharacters(in: CharacterSet(charactersIn: "\"' ").union(.whitespaces))
            let family = _generic[name.lowercased()] ?? name
            if manager.availableMembers(ofFontFamily: family) != nil { return manager.convert(font, toFamily: family) }
            if let named = NSFont(name: name, size: font.pointSize) { return named }
        }
        return font
    }

    private static func _size(_ value: String) -> CGFloat? {
        let number = value.prefix { $0.isNumber || $0 == "." }
        return Double(number).flatMap { $0 > 0 ? CGFloat($0) : nil }
    }

    private static func _shorthand(_ value: String, _ font: NSFont) -> NSFont {
        var font = font
        var family: [Substring] = []
        for token in value.split(separator: " ") {
            let lower = token.lowercased()
            let weight = Int(lower).flatMap { $0 % 100 == 0 && (100 ... 900).contains($0) ? $0 : nil }
            if ["italic", "oblique"].contains(lower) {
                font = font.with(.italicFontMask, true)
            } else if ["bold", "bolder"].contains(lower) || (weight ?? 0) >= 600 {
                font = font.with(.boldFontMask, true)
            } else if lower == "normal" || weight != nil {
                continue
            } else if let size = _size(lower) {
                font = NSFontManager.shared.convert(font, toSize: size)
            } else {
                family.append(token)
            }
        }
        return family.isEmpty ? font : _family(family.joined(separator: " "), font)
    }

    private static func _color(_ value: String) -> NSColor? {
        let text = value.lowercased().filter { !$0.isWhitespace }
        if text.hasPrefix("rgb("), text.hasSuffix(")") {
            let parts = text.dropFirst(4).dropLast().split(separator: ",").compactMap { Double($0) }
            return parts.count == 3 ? RGBA(parts[0], parts[1], parts[2]).ns : nil
        }
        guard text.hasPrefix("#") else { return nil }
        var hex = String(text.dropFirst())
        if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
        guard hex.count == 6 || hex.count == 8, let value = UInt32(hex, radix: 16) else { return nil }
        let rgba = hex.count == 8 ? value : value << 8 | 0xFF
        return RGBA(Double(rgba >> 24 & 0xFF), Double(rgba >> 16 & 0xFF), Double(rgba >> 8 & 0xFF), Double(rgba & 0xFF)).ns
    }

    private final class _Reader: NSObject, XMLParserDelegate {
        let out = NSMutableAttributedString()
        private var stack: [TextAttributes]

        init(base: TextAttributes) {
            stack = [base]
        }

        func parser(
            _ parser: XMLParser,
            didStartElement elementName: String,
            namespaceURI: String?,
            qualifiedName: String?,
            attributes: [String: String]
        ) {
            var attrs = stack[stack.count - 1]
            if elementName == "b" || elementName == "i" {
                let font = attrs[.font] as? NSFont ?? NSFont.standard
                attrs[.font] = font.with(elementName == "b" ? .boldFontMask : .italicFontMask, true)
            }
            if let style = attributes["style"] {
                RichText.apply(style, to: &attrs)
            }
            stack.append(attrs)
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
            let attrs = stack.removeLast()
            guard elementName == "p" else { return }
            let last = out.length > 0 ? out.attributes(at: out.length - 1, effectiveRange: nil) : attrs
            out.append(NSAttributedString(string: "\n", attributes: last))
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            let text = string.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            out.append(NSAttributedString(string: text, attributes: stack[stack.count - 1]))
        }
    }
}

extension ToolParams {
    var attributes: TextAttributes {
        var attrs: TextAttributes = [
            .font: nsFont,
            .foregroundColor: color.ns,
            .paragraphStyle: RichText.paragraph(alignment, in: [:])
        ]
        if underline { attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if strike { attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        return attrs
    }

    init(_ attrs: TextAttributes, base: ToolParams) {
        self = base
        let face = attrs[.font] as? NSFont ?? base.nsFont
        let traits = face.fontDescriptor.symbolicTraits
        font = face.familyName ?? face.fontName
        fontSize = face.pointSize
        bold = traits.contains(.bold)
        italic = traits.contains(.italic)
        color = (attrs[.foregroundColor] as? NSColor).map(RGBA.init) ?? base.color
        underline = RichText.flag(attrs[.underlineStyle])
        strike = RichText.flag(attrs[.strikethroughStyle])
        alignment = TextAlign((attrs[.paragraphStyle] as? NSParagraphStyle)?.alignment ?? .left)
    }

    func restyle(_ attrs: TextAttributes, from old: ToolParams) -> TextAttributes {
        let manager = NSFontManager.shared
        var out = attrs
        var face = attrs[.font] as? NSFont ?? nsFont
        if font != old.font { face = manager.convert(face, toFamily: font) }
        if fontSize != old.fontSize { face = manager.convert(face, toSize: fontSize) }
        if bold != old.bold { face = face.with(.boldFontMask, bold) }
        if italic != old.italic { face = face.with(.italicFontMask, italic) }
        out[.font] = face
        if color != old.color { out[.foregroundColor] = color.ns }
        if underline != old.underline { out[.underlineStyle] = underline ? NSUnderlineStyle.single.rawValue : nil }
        if strike != old.strike { out[.strikethroughStyle] = strike ? NSUnderlineStyle.single.rawValue : nil }
        if alignment != old.alignment { out[.paragraphStyle] = RichText.paragraph(alignment, in: attrs) }
        return out
    }
}

extension RGBA {
    /// css hex with alpha byte only when translucent
    var hex: String {
        "#" + (a < 1 ? [r, g, b, a] : [r, g, b]).map { String(format: "%02X", Int(($0 * 255).rounded())) }.joined()
    }
}

extension PDFAnnotation {
    var textAttributes: TextAttributes {
        var attrs: TextAttributes = [
            .font: font ?? .systemFont(ofSize: 12),
            .foregroundColor: fontColor ?? .black,
            .paragraphStyle: RichText.paragraph(TextAlign(alignment), in: [:])
        ]
        if let style = value(forAnnotationKey: .defaultStyle) as? String {
            RichText.apply(style, to: &attrs)
        }
        return attrs
    }

    var richText: NSAttributedString {
        get {
            let base = textAttributes
            if let xhtml = value(forAnnotationKey: .richText) as? String, let text = RichText.read(xhtml, base: base) {
                return text
            }
            return NSAttributedString(string: contents ?? "", attributes: base)
        }
        set {
            let attrs = newValue.length > 0 ? newValue.attributes(at: 0, effectiveRange: nil) : textAttributes
            let font = attrs[.font] as? NSFont ?? .systemFont(ofSize: 12)
            let color = attrs[.foregroundColor] as? NSColor ?? .black
            contents = newValue.string
            self.font = font
            fontColor = color
            alignment = TextAlign((attrs[.paragraphStyle] as? NSParagraphStyle)?.alignment ?? .left).ns
            setValue(FreeTextLayout.style(font: font, color: RGBA(color)), forAnnotationKey: .defaultStyle)
            setValue(RichText.xhtml(newValue), forAnnotationKey: .richText)
        }
    }
}

extension PDFDocument {
    func loadRichText() {
        for index in 0 ..< pageCount {
            guard let page = page(at: index), let dict = page.pageRef?.dictionary else { continue }
            var found = Self._richTexts(dict)
            guard !found.isEmpty else { continue }
            for annotation in page.annotations where annotation.type == "FreeText" {
                guard let match = found.firstIndex(where: { _near($0.rect, annotation.bounds) }) else { continue }
                annotation.setValue(found.remove(at: match).xhtml, forAnnotationKey: .richText)
            }
        }
    }

    private func _near(_ a: CGRect, _ b: CGRect) -> Bool {
        max(abs(a.minX - b.minX), abs(a.minY - b.minY), abs(a.maxX - b.maxX), abs(a.maxY - b.maxY)) < 0.5
    }

    private static func _richTexts(_ page: CGPDFDictionaryRef) -> [(rect: CGRect, xhtml: String)] {
        var annots: CGPDFArrayRef?
        guard CGPDFDictionaryGetArray(page, "Annots", &annots), let annots else { return [] }
        return (0 ..< CGPDFArrayGetCount(annots)).compactMap { index in
            var dict: CGPDFDictionaryRef?
            var subtype: UnsafePointer<CChar>?
            var box: CGPDFArrayRef?
            guard CGPDFArrayGetDictionary(annots, index, &dict), let dict,
                  CGPDFDictionaryGetName(dict, "Subtype", &subtype), let subtype, String(cString: subtype) == "FreeText",
                  CGPDFDictionaryGetArray(dict, "Rect", &box), let box, CGPDFArrayGetCount(box) == 4,
                  let xhtml = _text(dict, "RC") else { return nil }
            let values = (0 ..< 4).map { index in
                var value: CGPDFReal = 0
                CGPDFArrayGetNumber(box, index, &value)
                return value
            }
            return (CGRect(x: values[0], y: values[1], width: values[2] - values[0], height: values[3] - values[1]).standardized, xhtml)
        }
    }

    private static func _text(_ dict: CGPDFDictionaryRef, _ key: String) -> String? {
        if let text = PDFLookup.text(dict, key) { return text }
        var stream: CGPDFStreamRef?
        var format = CGPDFDataFormat.raw
        guard CGPDFDictionaryGetStream(dict, key, &stream), let stream, let data = CGPDFStreamCopyData(stream, &format) as Data? else {
            return nil
        }
        if data.starts(with: [0xFE, 0xFF]) { return String(data: data.dropFirst(2), encoding: .utf16BigEndian) }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
    }
}

extension String {
    var xmlEscaped: String {
        replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "'", with: "&apos;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
