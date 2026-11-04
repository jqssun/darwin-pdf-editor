import AppKit
import CoreText
import SwiftUI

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
        parts.append("font-size:" + points(font.pointSize))
        return parts.joined(separator: ";")
    }

    static func points(_ size: CGFloat) -> String {
        PDFValue.format(size) + "pt"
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
    var hex: String {
        "#" + [r, g, b].map { String(format: "%02X", Int(($0 * 255).rounded())) }.joined()
    }
}

extension Annot {
    var textAttributes: TextAttributes {
        var attrs = DefaultAppearance(defaultAppearance ?? "").attributes(
            alignment: alignment,
            resources: store.lookup(doc.acroForm, "DR"),
            in: store
        )
        if let style = defaultStyle {
            RichText.apply(style, to: &attrs)
        }
        return attrs
    }

    var attributedText: NSAttributedString {
        get {
            let base = textAttributes
            if let xhtml = richText, let text = RichText.read(xhtml, base: base) {
                return text
            }
            return NSAttributedString(string: contents ?? "", attributes: base)
        }
        nonmutating set {
            let attrs = newValue.length > 0 ? newValue.attributes(at: 0, effectiveRange: nil) : textAttributes
            let font = attrs[.font] as? NSFont ?? .standard
            let color = (attrs[.foregroundColor] as? NSColor).map(RGBA.init) ?? .black
            let align = TextAlign((attrs[.paragraphStyle] as? NSParagraphStyle)?.alignment ?? .left)
            contents = newValue.string
            doc.addFont("Helv")
            defaultAppearance = DefaultAppearance(font: "Helv", size: font.pointSize, color: color).string
            alignment = FreeTextLayout.quadding.firstIndex(of: align) ?? 0
            defaultStyle = FreeTextLayout.style(font: font, color: color)
            richText = RichText.xhtml(newValue)
        }
    }
}

extension DefaultAppearance {
    func attributes(alignment: Int, resources: PDFValue?, in store: PDFObjects) -> TextAttributes {
        [
            .font: font(size: size > 0 ? size : 12, resources: resources, in: store),
            .foregroundColor: NSColor(cgColor: color) ?? .black,
            .paragraphStyle: RichText.paragraph(FreeTextLayout.quadding[min(max(alignment, 0), 2)], in: [:])
        ]
    }
}

enum FreeTextLayout {
    static let inset: CGFloat = 2
    static let quadding: [TextAlign] = [.left, .center, .right]

    static func size(of text: NSAttributedString, maxWidth: CGFloat) -> CGSize {
        let size = CTFramesetterSuggestFrameSizeWithConstraints(
            CTFramesetterCreateWithAttributedString(text),
            CFRange(),
            nil,
            CGSize(width: maxWidth, height: .greatestFiniteMagnitude),
            nil
        )
        return CGSize(width: ceil(size.width), height: ceil(size.height))
    }

    static func draw(_ text: NSAttributedString, in rect: CGRect, context: CGContext) {
        let setter = CTFramesetterCreateWithAttributedString(text)
        let frame = CTFramesetterCreateFrame(setter, CFRange(), CGPath(rect: rect, transform: nil), nil)
        context.saveGState()
        context.textMatrix = .identity
        CTFrameDraw(frame, context)
        context.restoreGState()
    }

    static func used(_ text: NSAttributedString, in rect: CGRect) -> CGRect {
        let frame = CTFramesetterCreateFrame(
            CTFramesetterCreateWithAttributedString(text),
            CFRange(),
            CGPath(rect: rect, transform: nil),
            nil
        )
        let lines = CTFrameGetLines(frame) as? [CTLine] ?? []
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(), &origins)
        return zip(lines, origins).reduce(CGRect.null) { used, line in
            var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
            let width = CTLineGetTypographicBounds(line.0, &ascent, &descent, &leading)
            return used.union(CGRect(x: rect.minX + line.1.x, y: rect.minY + line.1.y - descent, width: width, height: ascent + descent))
        }
    }

    static func fit(_ text: NSAttributedString, typing: TextAttributes, topLeft: CGPoint, maxWidth: CGFloat) -> CGRect {
        let sample = text.length > 0 ? text : NSAttributedString(string: " ", attributes: typing)
        let font = sample.attribute(.font, at: 0, effectiveRange: nil) as? NSFont ?? .systemFont(ofSize: 12)
        let pad = inset * 2
        let fitted = size(of: sample, maxWidth: max(maxWidth - pad, font.pointSize))
        let width = max(fitted.width, font.pointSize) + pad
        let height = fitted.height + pad
        return CGRect(x: topLeft.x, y: topLeft.y - height, width: width, height: height)
    }

    static func style(font: NSFont, color: RGBA) -> String {
        "font-family: \(font.familyName ?? font.fontName); font-size: \(RichText.points(font.pointSize)); color: \(color.hex)"
    }

    static func line(_ text: String, font: NSFont, color: NSColor) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            .font: font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color.cgColor
        ]))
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
