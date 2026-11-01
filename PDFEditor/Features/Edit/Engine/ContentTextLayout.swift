import AppKit

struct ContentTextLine {
    var glyphs: [ContentGlyph]
    var frame: CGRect
    var baseline: CGFloat
    var size: CGFloat
}

struct ContentTextBlock {
    let angle: CGFloat
    var lines: [ContentTextLine]

    var frame: CGRect {
        lines.reduce(CGRect.null) { $0.union($1.frame) }
    }

    var glyphs: [ContentGlyph] {
        lines.flatMap(\.glyphs)
    }

    var toPage: CGAffineTransform {
        CGAffineTransform(rotationAngle: angle)
    }

    var spacing: CGFloat {
        guard lines.count > 1 else { return 0 }
        return (lines[0].baseline - lines[lines.count - 1].baseline) / CGFloat(lines.count - 1)
    }

    var alignment: NSTextAlignment {
        guard lines.count > 1 else { return .left }
        let slack = (lines.map(\.size).max() ?? 10) * 0.5
        func aligned(_ values: [CGFloat]) -> Bool {
            (values.max() ?? 0) - (values.min() ?? 0) < slack
        }
        let body = lines.dropLast()
        if aligned(lines.map(\.frame.minX)) {
            return body.count > 1 && aligned(body.map(\.frame.maxX)) && !aligned(lines.map(\.frame.maxX)) ? .justified : .left
        }
        if aligned(lines.map(\.frame.maxX)) { return .right }
        if aligned(lines.map(\.frame.midX)) { return .center }
        return .left
    }

    func contains(_ point: CGPoint) -> Bool {
        frame.insetBy(dx: -2, dy: -2).contains(point.applying(toPage.inverted()))
    }

    func line(at point: CGPoint) -> ContentTextBlock? {
        let local = point.applying(toPage.inverted())
        return lines.first { $0.frame.insetBy(dx: -2, dy: -2).contains(local) }.map { ContentTextBlock(angle: angle, lines: [$0]) }
    }

    func attributed() -> NSAttributedString {
        let out = NSMutableAttributedString()
        var fonts: [ObjectIdentifier: NSFont] = [:]
        let breaks = alignment == .center || alignment == .right
        for (index, line) in lines.enumerated() {
            if index > 0, let last = out.string.last, last != " " {
                let previous = lines[index - 1]
                let hard = breaks || previous.frame.maxX < frame.maxX - max(previous.size * 2, frame.width * 0.15)
                out.append(NSAttributedString(
                    string: hard ? "\n" : " ",
                    attributes: out.attributes(at: out.length - 1, effectiveRange: nil)
                ))
            }
            for (offset, glyph) in line.glyphs.enumerated() where !glyph.text.isEmpty {
                let key = ObjectIdentifier(glyph.font)
                let size = (glyph.size * 10).rounded() / 10
                let font = fonts[key].flatMap { $0.pointSize == size ? $0 : nil } ?? ContentTextLayout.font(
                    for: glyph.font,
                    size: size,
                    text: glyph.text
                )
                fonts[key] = font
                let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor(cgColor: glyph.color) ?? .black]
                if offset > 0 {
                    let previous = line.glyphs[offset - 1]
                    let gap = (glyph.bounds.applying(toPage.inverted()).minX - previous.bounds.applying(toPage.inverted()).maxX)
                    if gap > glyph.size * 0.2, previous.text != " ", glyph.text != " " {
                        out.append(NSAttributedString(string: " ", attributes: attributes))
                    }
                }
                out.append(NSAttributedString(string: glyph.text, attributes: attributes))
            }
        }
        let style = NSMutableParagraphStyle()
        style.alignment = alignment
        if lines.count > 1 {
            style.minimumLineHeight = spacing
            style.maximumLineHeight = spacing
        }
        if let first = lines.first, alignment == .left || alignment == .justified {
            style.firstLineHeadIndent = max(0, first.frame.minX - frame.minX)
        }
        out.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: out.length))
        return out
    }
}

enum ContentTextLayout {
    static func blocks(_ glyphs: [ContentGlyph]) -> [ContentTextBlock] {
        var groups: [CGFloat: [ContentGlyph]] = [:]
        for glyph in glyphs where !glyph.invisible && glyph.size > 0.5 {
            let quarter = CGFloat.pi / 2
            let snapped = (glyph.angle / quarter).rounded() * quarter
            guard abs(glyph.angle - snapped) < 0.09 else { continue }
            let angle = snapped == -.pi ? .pi : snapped
            groups[angle, default: []].append(glyph)
        }
        return groups.flatMap { angle, glyphs in _blocks(_lines(glyphs, angle: angle), angle: angle) }
    }

    static func font(for font: ContentFont, size: CGFloat, text: String) -> NSFont {
        if let found = FontResolver.font(named: font.name, size: size, rollback: false), FontResolver.canDisplay(text, with: found) {
            return found
        }
        if let program = font.program, let descriptor = CTFontManagerCreateFontDescriptorFromData(program as CFData) {
            let embedded = CTFontCreateWithFontDescriptor(descriptor, size, nil) as NSFont
            if FontResolver.canDisplay(text, with: embedded) { return embedded }
        }
        return FontResolver.font(named: font.name, size: size) ?? NSFont(name: "Helvetica", size: size) ?? .systemFont(ofSize: size)
    }

    private static func _lines(_ glyphs: [ContentGlyph], angle: CGFloat) -> [ContentTextLine] {
        let back = CGAffineTransform(rotationAngle: -angle)
        var lines: [ContentTextLine] = []
        for glyph in glyphs {
            let frame = glyph.bounds.applying(back)
            let baseline = glyph.origin.applying(back).y
            let match = lines.lastIndex { line in
                abs(line.baseline - baseline) < min(line.size, glyph.size) * 0.3
                    && frame.minX < line.frame.maxX + glyph.size * 1.5 && frame.maxX > line.frame.minX - glyph.size * 1.5
            }
            if let match {
                lines[match].glyphs.append(glyph)
                lines[match].frame = lines[match].frame.union(frame)
                lines[match].size = max(lines[match].size, glyph.size)
            } else {
                lines.append(ContentTextLine(glyphs: [glyph], frame: frame, baseline: baseline, size: glyph.size))
            }
        }
        return lines.map { line in
            var sorted = line
            sorted.glyphs.sort { $0.bounds.applying(back).midX < $1.bounds.applying(back).midX }
            return sorted
        }
    }

    private static func _blocks(_ lines: [ContentTextLine], angle: CGFloat) -> [ContentTextBlock] {
        var blocks: [ContentTextBlock] = []
        for line in lines.sorted(by: { $0.baseline > $1.baseline || $0.baseline == $1.baseline && $0.frame.minX < $1.frame.minX }) {
            let candidates = blocks.indices.filter { index in
                let block = blocks[index]
                guard let last = block.lines.last, line.text.trimmingCharacters(in: .whitespaces).isEmpty == false else { return false }
                let delta = last.baseline - line.baseline
                let ratio = line.size / max(last.size, 0.1)
                let frame = block.frame
                return ratio > 0.7 && ratio < 1.4 && delta > last.size * 0.5 && delta < last.size * 2
                    && (block.lines.count < 2 || abs(delta - block.spacing) < last.size * 0.3)
                    && line.frame.minX < frame.maxX && line.frame.maxX > frame.minX
            }
            if let best = candidates
                .min(by: { blocks[$0].lines.last!.baseline - line.baseline < blocks[$1].lines.last!.baseline - line.baseline })
            {
                blocks[best].lines.append(line)
            } else {
                blocks.append(ContentTextBlock(angle: angle, lines: [line]))
            }
        }
        return blocks
    }
}

extension ContentTextLine {
    var text: String {
        glyphs.map(\.text).joined()
    }
}
