#if os(macOS)
import AppKit
#else
import UIKit
#endif

struct ContentTextLine {
    var glyphs: [ContentGlyph]
    var frame: CGRect
    var baseline: CGFloat
    var size: CGFloat
}

struct ContentTextBlock {
    let angle: CGFloat
    var vertical = false
    var skew: CGFloat = 0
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

    var rightToLeft: Bool {
        ContentTextLayout._rightToLeft(lines.map(\.text).joined())
    }

    var alignment: NSTextAlignment {
        _alignment(rightToLeft: rightToLeft)
    }

    private func _alignment(rightToLeft: Bool) -> NSTextAlignment {
        let start: NSTextAlignment = rightToLeft ? .natural : .left
        guard lines.count > 1 else { return start }
        let slack = (lines.map(\.size).max() ?? 10) * 0.5
        func aligned(_ edge: (ContentTextLine) -> CGFloat, _ lines: some Collection<ContentTextLine>) -> Bool {
            let values = lines.map(edge)
            return (values.max() ?? 0) - (values.min() ?? 0) < slack
        }
        let head: (ContentTextLine) -> CGFloat = rightToLeft ? { $0.frame.maxX } : { $0.frame.minX }
        let tail: (ContentTextLine) -> CGFloat = rightToLeft ? { $0.frame.minX } : { $0.frame.maxX }
        let body = lines.dropLast()
        if aligned(head, lines) {
            return body.count > 1 && aligned(tail, body) && !aligned(tail, lines) ? .justified : start
        }
        if aligned(tail, lines) { return rightToLeft ? .left : .right }
        if aligned({ $0.frame.midX }, lines) { return .center }
        return start
    }

    func contains(_ point: CGPoint) -> Bool {
        frame.insetBy(dx: -2, dy: -2).contains(point.applying(toPage.inverted()))
    }

    func line(at point: CGPoint) -> ContentTextBlock? {
        let local = point.applying(toPage.inverted())
        return lines.first { $0.frame.insetBy(dx: -2, dy: -2).contains(local) }.map {
            ContentTextBlock(angle: angle, vertical: vertical, skew: skew, lines: [$0])
        }
    }

    func attributed() -> NSAttributedString {
        let out = NSMutableAttributedString()
        var fonts: [ObjectIdentifier: PlatformFont] = [:]
        let rightToLeft = rightToLeft
        let alignment = _alignment(rightToLeft: rightToLeft)
        let start: NSTextAlignment = rightToLeft ? .natural : .left
        let breaks = alignment == .center || alignment == (rightToLeft ? .left : .right)
        let back = toPage.inverted()
        for (index, line) in lines.enumerated() {
            if index > 0, let last = out.string.last, last != " " {
                let previous = lines[index - 1]
                let slack = max(previous.size * 2, frame.width * 0.15)
                let hard = breaks || (rightToLeft ? previous.frame.minX > frame.minX + slack : previous.frame.maxX < frame.maxX - slack)
                if hard || !ContentTextLayout.wide(String(last)) && !ContentTextLayout.wide(line.text) {
                    out.append(NSAttributedString(
                        string: hard ? "\n" : " ",
                        attributes: out.attributes(at: out.length - 1, effectiveRange: nil)
                    ))
                }
            }
            var units: [NSAttributedString] = []
            for (offset, glyph) in line.glyphs.enumerated() where !glyph.text.isEmpty {
                let key = ObjectIdentifier(glyph.font)
                let size = (glyph.size * 10).rounded() / 10
                let font = fonts[key].flatMap { $0.pointSize == size ? $0 : nil } ?? ContentTextLayout.font(
                    for: glyph.font,
                    size: size,
                    text: glyph.text
                )
                fonts[key] = font
                let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: glyph.color.platform]
                if offset > 0 {
                    let previous = line.glyphs[offset - 1]
                    let gap = glyph.frame(back).minX - previous.frame(back).maxX
                    if gap > glyph.size * 0.2, previous.text != " ", glyph.text != " " {
                        units.append(NSAttributedString(string: " ", attributes: attributes))
                    }
                }
                units.append(NSAttributedString(string: ContentTextLayout._unshaped(glyph.text), attributes: attributes))
            }
            ContentTextLayout._logical(units, rightToLeft: rightToLeft).forEach(out.append)
        }
        let style = NSMutableParagraphStyle()
        style.alignment = alignment
        if rightToLeft { style.baseWritingDirection = .rightToLeft }
        if lines.count > 1 {
            style.minimumLineHeight = spacing
            style.maximumLineHeight = spacing
        }
        if let first = lines.first, alignment == start || alignment == .justified {
            style.firstLineHeadIndent = max(0, rightToLeft ? frame.maxX - first.frame.maxX : first.frame.minX - frame.minX)
        }
        out.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: out.length))
        return out
    }
}

enum ContentTextLayout {
    private struct Direction: Hashable {
        let degrees: Int
        let vertical: Bool
    }

    static func blocks(_ glyphs: [ContentGlyph]) -> [ContentTextBlock] {
        var groups: [Direction: [ContentGlyph]] = [:]
        for glyph in _columns(glyphs) where !glyph.invisible && glyph.size > 0.5 {
            let degrees = glyph.flow * 180 / .pi
            let right = (degrees / 90).rounded() * 90
            let bucket = Int(abs(degrees - right) <= 1 ? right : degrees.rounded())
            groups[Direction(degrees: (bucket % 360 + 360) % 360, vertical: glyph.vertical), default: []].append(glyph)
        }
        return groups.flatMap { direction, glyphs in
            let base = remainder(CGFloat(direction.degrees) * .pi / 180, 2 * .pi)
            let angle = direction.degrees % 90 == 0
                ? base
                : base + glyphs.map { remainder($0.flow - base, 2 * .pi) }.reduce(0, +) / CGFloat(glyphs.count)
            return _blocks(_lines(glyphs, angle: angle), angle: angle, vertical: direction.vertical)
        }
    }

    static func font(for font: ContentFont, size: CGFloat, text: String) -> PlatformFont {
        if let found = FontResolver.font(named: font.name, size: size, rollback: false), FontResolver.canDisplay(text, with: found) {
            return found
        }
        if let embedded = font.embedded(size: size).map({ $0 as PlatformFont }), FontResolver.canDisplay(text, with: embedded) {
            return embedded
        }
        return font.fallback(size: size)
    }

    fileprivate static func _rightToLeft(_ text: String) -> Bool {
        let letters = _runs(text, rightToLeft: nil).reduce(0) { count, run in
            let part = (text as NSString).substring(with: NSRange(run.range)).unicodeScalars.filter(CharacterSet.letters.contains).count
            return count + (run.rightToLeft ? part : -part)
        }
        return letters > 0
    }

    fileprivate static func _logical(_ units: [NSAttributedString], rightToLeft: Bool) -> [NSAttributedString] {
        guard units.count > 1 else { return units }
        let owners = units.indices.flatMap { Array(repeating: $0, count: units[$0].length) }
        var seen = Set<Int>()
        let order = _runs(units.map(\.string).joined(), rightToLeft: rightToLeft).flatMap { run in
            let members = run.range.map { owners[$0] }
            return run.rightToLeft ? members.reversed() : members
        }
        return order.filter { seen.insert($0).inserted }.map { units[$0] }
    }

    fileprivate static func _unshaped(_ text: String) -> String {
        text.unicodeScalars.contains { (0xFB00 ... 0xFDFF).contains($0.value) || (0xFE70 ... 0xFEFE).contains($0.value) }
            ? text.precomposedStringWithCompatibilityMapping
            : text
    }

    private static func _runs(_ text: String, rightToLeft: Bool?) -> [(range: Range<Int>, rightToLeft: Bool)] {
        let style = NSMutableParagraphStyle()
        style.baseWritingDirection = rightToLeft.map { $0 ? .rightToLeft : .leftToRight } ?? .natural
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.paragraphStyle: style]))
        return (CTLineGetGlyphRuns(line) as? [CTRun] ?? []).map { run in
            let range = CTRunGetStringRange(run)
            return (range.location ..< range.location + range.length, CTRunGetStatus(run).contains(.rightToLeft))
        }
    }

    static func wide(_ text: String) -> Bool {
        text.unicodeScalars.first.map { $0.value >= 0x2E80 } ?? false
    }

    private static func _columns(_ glyphs: [ContentGlyph]) -> [ContentGlyph] {
        let boxes = glyphs.map { glyph -> CGRect? in
            guard !glyph.vertical, wide(glyph.text) else { return nil }
            let origin = glyph.origin.applying(CGAffineTransform(rotationAngle: -glyph.angle))
            return CGRect(x: origin.x, y: origin.y - glyph.size * 0.12, width: glyph.advance, height: glyph.size)
        }
        func fits(_ upper: Int, _ lower: Int) -> Bool {
            abs(remainder(glyphs[upper].angle - glyphs[lower].angle, 2 * .pi)) < 0.01 && abs(glyphs[upper].size - glyphs[lower].size) <
                glyphs[upper].size * 0.2
        }
        var marked = Set<Int>()
        for index in glyphs.indices.dropFirst() {
            guard let top = boxes[index - 1], let bottom = boxes[index], fits(index - 1, index) else { continue }
            let gap = top.minY - bottom.maxY
            if abs(top.midX - bottom.midX) < top.height * 0.25, gap > -top.height * 0.6, gap < top.height * 0.25 {
                marked.formUnion([index - 1, index])
            }
        }
        for index in glyphs.indices.dropFirst() where marked.contains(index - 1) != marked.contains(index) {
            let (anchor, lone) = marked.contains(index) ? (index, index - 1) : (index - 1, index)
            guard let column = boxes[anchor], let box = boxes[lone], fits(anchor, lone) else { continue }
            var start = anchor
            while marked.contains(start - 1), let above = boxes[start - 1], abs(above.midX - column.midX) < column.height * 0.25 {
                start -= 1
            }
            let shift = (column.midX - box.midX) * (lone > anchor ? 1 : -1)
            if let top = boxes[start], abs(box.maxY - top.maxY) < column.height * 0.5, shift > column.height * 0.8,
               shift < column.height * 3
            {
                marked.insert(lone)
            }
        }
        var out = glyphs
        for index in marked {
            guard let box = boxes[index] else { continue }
            let turn = CGAffineTransform(rotationAngle: glyphs[index].angle)
            out[index].vertical = true
            out[index].quad = box.corners.map { $0.applying(turn) }
            out[index].bounds = out[index].frame(.identity)
        }
        return out
    }

    private static func _lines(_ glyphs: [ContentGlyph], angle: CGFloat) -> [ContentTextLine] {
        let back = CGAffineTransform(rotationAngle: -angle)
        var lines: [ContentTextLine] = []
        for glyph in glyphs {
            let origin = glyph.origin.applying(back).y
            let skew = glyph.vertical ? 0 : glyph.skew
            let frame = glyph.frame(back.concatenating(CGAffineTransform(a: 1, b: 0, c: -skew, d: 1, tx: skew * origin, ty: 0)))
            let baseline = glyph.vertical ? frame.midY : origin
            let matches = lines.indices.filter { index in
                let line = lines[index]
                return abs(line.baseline - baseline) < min(line.size, glyph.size) * 0.3
                    && frame.minX < line.frame.maxX + glyph.size * 1.5 && frame.maxX > line.frame.minX - glyph.size * 1.5
            }
            if let match = matches.first {
                for other in matches.dropFirst().reversed() {
                    let line = lines.remove(at: other)
                    lines[match]._join(line.glyphs, frame: line.frame, size: line.size)
                }
                lines[match]._join([glyph], frame: frame, size: glyph.size)
            } else {
                lines.append(ContentTextLine(glyphs: [glyph], frame: frame, baseline: baseline, size: glyph.size))
            }
        }
        return lines.map { line in
            var sorted = line
            sorted.glyphs.sort { $0.frame(back).midX < $1.frame(back).midX }
            return sorted
        }
    }

    private static func _blocks(_ lines: [ContentTextLine], angle: CGFloat, vertical: Bool) -> [ContentTextBlock] {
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
                blocks.append(ContentTextBlock(angle: angle, vertical: vertical, lines: [line]))
            }
        }
        return blocks.map { block in
            var out = block
            let skews = block.glyphs.map(\.skew).sorted()
            out.skew = vertical ? 0 : (skews[skews.count / 2] * 1000).rounded() / 1000
            return out
        }
    }
}

extension ContentTextLine {
    var text: String {
        glyphs.map(\.text).joined()
    }

    fileprivate mutating func _join(_ glyphs: [ContentGlyph], frame: CGRect, size: CGFloat) {
        self.glyphs += glyphs
        self.frame = self.frame.union(frame)
        self.size = max(self.size, size)
    }
}
