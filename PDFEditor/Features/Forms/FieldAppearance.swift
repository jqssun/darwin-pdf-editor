#if os(macOS)
import AppKit
#else
import UIKit
#endif

@MainActor
enum FieldAppearance {
    private nonisolated static let highlight: [Double] = [0.6, 0.757, 0.855]
    private static let quiet: Set = ["AP", "AS", "M", "F", "Ff", "AA", "TU", "TM", "T", "DV", "P", "NM", "Parent", "Lock", "SV"]
    private static let restyling: Set = ["MK", "DA", "BS", "Border", "Ff", "MaxLen"]
    private nonisolated static let least: CGFloat = 4
    private nonisolated static let standard: CGFloat = 12
    nonisolated static let dingbat = "ZaDb"

    private enum Redraw: Comparable {
        case value
        case build
        case restyle
    }

    static func drawer(for widget: Annot) -> ((CGContext) -> Void)? {
        let field = widget.field
        guard let kind = field.kind else { return nil }
        let scratch = Doc(store: .blank())
        guard let form = _form(widget, field: field, kind: kind, on: widget.isOn, into: scratch.store) else { return nil }
        let entries: [String: PDFValue] = ["Subtype": .name("Widget"), "Rect": .rect(widget.rect), "AP": .dict(["N": form])]
        let copy = Annot(num: scratch.store.add(.dict(entries)).ref ?? 0, doc: scratch)
        let renderer = AppearanceRenderer()
        return { renderer.draw(copy, in: $0) }
    }

    static func refresh(_ field: Field, text: String? = nil) {
        _refresh(field, text: text, redraw: .value)
    }

    static func refresh(changedIn doc: Doc, display: (Field) -> String?) {
        for (field, redraw) in _changed(doc) {
            _refresh(field, text: display(field), redraw: redraw)
        }
    }

    static func prepare(_ doc: Doc, display: (Field) -> String?) {
        let store = doc.store
        let all = store.lookup(doc.acroForm, "NeedAppearances") == .bool(true)
        var fields = _changed(doc)
        for field in doc.fields where field.kind != nil {
            if field.widgets.contains(where: { all || store.dict($0.dict["AP"])["N"] == nil }) { fields[field] = max(fields[field] ?? .build, .build) }
            guard field.isButton else { continue }
            for widget in field.widgets where widget.state == nil && widget.onState != nil {
                widget.state = field.value?.name == widget.onState ? widget.onState : Field.off
            }
        }
        for (field, redraw) in fields {
            _refresh(field, text: display(field), redraw: redraw)
        }
    }

    static func font(for widget: Annot, text: String) -> PlatformFont {
        let field = widget.field
        let style = Style(widget, field: field, showing: [text])
        return style.face.system(field.flags.contains(.multiline) ? style.linesSize(text) : style.lineSize(text))
    }

    static func declaredFont(for widget: Annot) -> PlatformFont {
        let style = Style(widget, field: widget.field, showing: [])
        return style.face.system(style.appearance.size > 0 ? style.appearance.size : standard)
    }

    static func fontSize(of widget: Annot, text: String?) -> CGFloat {
        let field = widget.field
        guard let kind = field.kind else { return standard }
        let content = _content(widget, field: field, kind: kind, text: text, on: true, down: false)
        let style = Style(widget, field: field, showing: content.texts)
        if case .check = content { return style.glyph()?.size ?? standard }
        guard content.texts.contains(where: { !$0.isEmpty }), let layout = style.layout(content) else { return standard }
        return layout.size
    }

    static func alignment(of widget: Annot) -> NSTextAlignment {
        FreeTextLayout.quadding[quadding(of: widget)].ns
    }

    nonisolated static func quadding(of widget: Annot) -> Int {
        min(max(widget.value("Q").int ?? widget.field.quadding, 0), 2)
    }

    private static func _changed(_ doc: Doc) -> [Field: Redraw] {
        let store = doc.store
        lazy var terminal = Dictionary(doc.fields.map { ($0.num, $0) }) { first, _ in first }
        var out: [Field: Redraw] = [:]
        for num in store.touched {
            guard let new = store.object(num)?.dict else { continue }
            let widget = store.resolve(new["Subtype"]).name == "Widget" ? Annot(num: num, doc: doc) : nil
            guard let old = store.original(num)?.dict else {
                if let field = widget?.field, field.kind != nil, store.dict(new["AP"])["N"] == nil { out[field] = .restyle }
                continue
            }
            let changed = Set(new.keys).union(old.keys).filter { new[$0] != old[$0] }
            var keys = changed.subtracting(quiet)
            if changed.contains("Ff"), _redrawn(old["Ff"], new["Ff"], store) { keys.insert("Ff") }
            guard !keys.isEmpty else { continue }
            guard let field = terminal[num] ?? widget?.field, field.kind != nil else { continue }
            let restyle = !keys.isDisjoint(with: restyling) || _resized(old, new, store)
            out[field] = max(out[field] ?? .value, restyle ? .restyle : .value)
        }
        return out
    }

    private static func _resized(_ old: [String: PDFValue], _ new: [String: PDFValue], _ store: PDFStore) -> Bool {
        guard old["Rect"] != new["Rect"], let before = store.resolve(old["Rect"]).rect?.standardized,
              let after = store.resolve(new["Rect"]).rect?.standardized else { return false }
        return abs(before.width - after.width) > 0.01 || abs(before.height - after.height) > 0.01
    }

    private static func _redrawn(_ old: PDFValue?, _ new: PDFValue?, _ store: PDFStore) -> Bool {
        let flags = [old, new].map { Field.Flags(rawValue: store.resolve($0).int ?? 0).intersection(.drawn) }
        return flags[0] != flags[1]
    }

    static func buildStates(_ widget: Annot, on name: String) {
        let field = widget.field
        let store = field.store
        guard let kind = field.kind, field.isButton,
              let checked = _form(widget, field: field, kind: kind, on: true, into: store),
              let cleared = _form(widget, field: field, kind: kind, on: false, into: store) else { return }
        let pressed = _pressed(widget) ? (
            _form(widget, field: field, kind: kind, on: true, down: true, into: store) ?? checked,
            _form(widget, field: field, kind: kind, on: false, down: true, into: store) ?? cleared
        ) : (checked, cleared)
        widget["AP"] = .dict(["N": .dict([name: checked, Field.off: cleared]), "D": .dict([name: pressed.0, Field.off: pressed.1])])
        if widget.state != name, widget.state != Field.off { widget.state = field.value?.name == name ? name : Field.off }
    }

    private static func _pressed(_ widget: Annot) -> Bool {
        let mk = widget.store.dict(widget.dict["MK"])
        return !(widget.store.resolve(mk["BG"]).numbers ?? []).isEmpty || mk["AC"] != nil
    }

    private static func _refresh(_ field: Field, text: String?, redraw: Redraw) {
        guard let kind = field.kind else { return }
        let store = field.store
        let restyle = redraw == .restyle
        for widget in field.widgets {
            let missing = store.dict(widget.dict["AP"])["N"] == nil
            switch kind {
            case .text, .combo, .list:
                if redraw == .value, _splice(widget, field: field, kind: kind, text: text) { continue }
                if let form = _form(widget, field: field, kind: kind, text: text, into: store) { widget.setAppearance(form) }
            case .checkbox, .radio:
                guard missing || restyle || widget.onState == nil else { continue }
                buildStates(widget, on: widget.onState ?? _onName(widget, field: field))
            case .push:
                guard missing || restyle && store.dict(widget.dict["MK"])["I"] == nil,
                      let form = _form(widget, field: field, kind: kind, into: store) else { continue }
                let down = _pressed(widget) ? _form(widget, field: field, kind: kind, down: true, into: store) ?? form : form
                widget["AP"] = .dict(["N": form, "D": down])
            case .signature:
                guard missing || restyle && field.value == nil,
                      let form = _form(widget, field: field, kind: kind, into: store) else { continue }
                widget.setAppearance(form)
            }
        }
    }

    private static func _form(
        _ widget: Annot,
        field: Field,
        kind: FieldKind,
        text: String? = nil,
        on: Bool = false,
        down: Bool = false,
        into store: PDFStore
    ) -> PDFValue? {
        let size = widget.rect.size
        guard size.width > 0, size.height > 0 else { return nil }
        if store === field.store {
            field.doc.addFont(widget.look.font)
            if field.isButton { field.doc.addFont(dingbat) }
        }
        let content = _content(widget, field: field, kind: kind, text: text, on: on, down: down)
        let style = Style(widget, field: field, down: down, showing: content.texts)
        var canvas = Canvas(store: store, source: field.store)
        canvas.add("q")
        if style.turn != 0 { canvas.add("\(style.transform.operands) cm") }
        canvas.frame(style)
        canvas.draw(content, style: style)
        canvas.add("Q")
        return canvas.form(size)
    }

    private static func _splice(_ widget: Annot, field: Field, kind: FieldKind, text: String?) -> Bool {
        let store = field.store
        let content = _content(widget, field: field, kind: kind, text: text, on: false, down: false)
        let style = Style(widget, field: field, showing: content.texts)
        var appearance = store.dict(widget.dict["AP"])
        guard case .stream = store.resolve(appearance["N"]) else { return false }
        var spliced = false
        field.doc.addFont(widget.look.font)
        for key in ["N", "D", "R"] {
            guard case let .stream(info, _) = store.resolve(appearance[key]), let data = try? store.decoded(appearance[key]) else { continue }
            let bytes = [UInt8](data)
            guard let ops = try? ContentStream.ops(Data(bytes)) else { continue }
            let range = _marked(ops)
            let outside = ops.filter { op in range.map { !$0.contains(op.range.lowerBound) } ?? true }
            let used = Set(outside.filter { $0.name == "Do" }.compactMap { $0.operands.first?.name })
            var resources = store.dict(info["Resources"])
            let forms = store.dict(resources["XObject"]).filter { used.contains($0.key) }
            resources["XObject"] = forms.isEmpty ? nil : .dict(forms)
            var canvas = Canvas(store: store, source: store, taken: Set(forms.keys))
            canvas.draw(content, style: style)
            for (category, entries) in canvas.resources {
                resources[category] = .dict(store.dict(resources[category]).merging(entries) { old, _ in old })
            }
            let section = Data(canvas.ops.utf8)
            let joined = if let range {
                Data(bytes[..<range.lowerBound]) + section + Data(bytes[range.upperBound...])
            } else {
                Data(bytes) + Data("\n".utf8) + section
            }
            var entries = info
            for drop in ["Filter", "DecodeParms", "Length", "DL"] {
                entries[drop] = nil
            }
            entries["Resources"] = .dict(resources)
            appearance[key] = store.add(.flate(joined, entries))
            spliced = true
        }
        if spliced { widget["AP"] = .dict(appearance) }
        return spliced
    }

    private static func _marked(_ ops: [ContentOp]) -> Range<Int>? {
        guard let start = ops.firstIndex(where: { $0.name == "BMC" && $0.operands.first?.name == "Tx" }) else { return nil }
        var depth = 0
        for op in ops[start...] {
            switch op.name {
            case "BMC", "BDC": depth += 1
            case "EMC":
                depth -= 1
                if depth == 0 { return ops[start].range.lowerBound ..< op.range.upperBound }
            default: break
            }
        }
        return nil
    }

    private static func _content(_ widget: Annot, field: Field, kind: FieldKind, text: String?, on: Bool, down: Bool) -> Content {
        switch kind {
        case .list:
            return .list(field.options.map(\.display), Set(field.selection), field.topIndex)
        case .combo:
            let value = field.string
            return .line(text ?? field.options.first { $0.export == value }?.display ?? value)
        case .text:
            let flags = field.flags
            var shown = text ?? field.string
            if flags.contains(.password) { shown = String(repeating: "\u{2022}", count: shown.count) }
            if let cells = _comb(field) { return .comb(shown, cells) }
            return flags.contains(.multiline) ? .lines(shown) : .line(shown)
        case .push:
            let mk = widget.store.dict(widget.dict["MK"])
            return .caption(widget.store.resolve(down ? mk["AC"] ?? mk["CA"] : mk["CA"]).text ?? "")
        case .checkbox, .radio:
            return on ? .check : .empty
        case .signature:
            return .empty
        }
    }

    private nonisolated static func _comb(_ field: Field) -> Int? {
        let flags = field.flags
        guard field.kind == .text, flags.contains(.comb), flags.isDisjoint(with: [.multiline, .password, .fileSelect]),
              let cells = field.maxLength, cells > 0 else { return nil }
        return cells
    }

    private nonisolated static func _shade(_ parts: [Double], _ change: (Double) -> Double) -> [Double] {
        parts.count == 4 ? parts.prefix(3) + [1 - change(1 - parts[3])] : parts.map(change)
    }

    private static func _onName(_ widget: Annot, field: Field) -> String {
        if field.kind == .radio, field.widgets.count > 1 { return String(field.widgets.firstIndex(of: widget) ?? 0) }
        return field.value?.name.flatMap { $0 == Field.off ? nil : $0 } ?? "Yes"
    }

    private enum Content {
        case line(String), caption(String), lines(String), comb(String, Int), list([String], Set<Int>, Int), check, empty

        var texts: [String] {
            switch self {
            case let .line(text), let .caption(text), let .lines(text), let .comb(text, _): [text]
            case let .list(options, _, _): options
            case .check, .empty: []
            }
        }
    }

    private struct Run {
        let text: String
        let at: CGPoint
    }

    private struct Layout {
        let size: CGFloat
        let runs: [Run]
        let clip: CGRect
        var highlights: [CGRect] = []
    }

    private struct Glyph {
        let glyph: String
        let code: UInt8?
        let size: CGFloat
        let at: CGPoint
        let font: PlatformFont
    }

    private struct Face {
        let name: String
        let ref: PDFValue?
        let font: ContentFont?
        let codes: [Character: UInt8]
        let base: PlatformFont

        init(_ appearance: DefaultAppearance, field: Field, showing texts: [String]) {
            let store = field.store
            name = appearance.font
            ref = store.dict(store.lookup(field.doc.acroForm, "DR", "Font"))[name]
            base = appearance.font(size: 12, resources: field.inherited("DR"), in: store)
            let dict = store.dict(ref)
            var codes: [Character: UInt8] = [:]
            var font: ContentFont?
            if !dict.isEmpty, store.resolve(dict["Subtype"]).name != "Type0", let parsed = try? ContentFont(dict, store: store) {
                for code in (0 ... 255).reversed() {
                    let text = parsed.text(UInt32(code))
                    if text.count == 1, let character = text.first { codes[character] = UInt8(code) }
                }
                font = texts.allSatisfy { $0.allSatisfy { codes[$0] != nil } } ? parsed : nil
            }
            self.codes = codes
            self.font = font
        }

        var ascent: CGFloat {
            font.map { CGFloat($0.ascent / 1000) } ?? base.ascender / base.pointSize
        }

        var descent: CGFloat {
            font.map { CGFloat($0.descent / 1000) } ?? base.descender / base.pointSize
        }

        var cap: CGFloat {
            base.capHeight / base.pointSize
        }

        var lead: CGFloat {
            ascent - descent
        }

        func width(_ text: String) -> CGFloat {
            guard let font else {
                return CGFloat(CTLineGetTypographicBounds(FreeTextLayout.line(text, font: base, color: .black), nil, nil, nil)) / base
                    .pointSize
            }
            return text.reduce(0) { $0 + CGFloat(font.width(UInt32(codes[$1] ?? 0))) }
        }

        func encoded(_ text: String) -> Data {
            Data(text.compactMap { codes[$0] })
        }

        func system(_ size: CGFloat) -> PlatformFont {
            base.resized(size)
        }
    }

    private struct Style {
        let kind: FieldKind
        let rect: CGRect
        let turn: Int
        let background: [Double]
        let border: [Double]
        let thickness: CGFloat
        let width: CGFloat
        let edge: String
        let dash: [CGFloat]
        let appearance: DefaultAppearance
        let alignment: Int
        let caption: String?
        let cells: Int?
        let face: Face
        let dingbats: (name: String, ref: PDFValue)?

        init(_ widget: Annot, field: Field, down: Bool = false, showing texts: [String]) {
            let store = widget.store
            let mk = store.dict(widget.dict["MK"])
            kind = field.kind ?? .text
            rect = widget.rect
            turn = ((store.resolve(mk["R"]).int ?? 0) / 90 * 90 % 360 + 360) % 360
            let fill = store.resolve(mk["BG"]).numbers ?? []
            background = down ? FieldAppearance._shade(fill) { $0 * 0.6 } : fill
            border = store.resolve(mk["BC"]).numbers ?? []
            thickness = widget.borderWidth
            width = DefaultAppearance.paint(border) == nil ? 0 : thickness
            edge = store.resolve(store.dict(widget.dict["BS"])["S"]).name ?? "S"
            dash = widget.dash
            appearance = widget.look
            alignment = FieldAppearance.quadding(of: widget)
            caption = store.resolve(mk["CA"]).text
            cells = FieldAppearance._comb(field)
            face = Face(appearance, field: field, showing: texts)
            let fonts = store.dict(store.lookup(field.doc.acroForm, "DR", "Font"))
            let name = store.lookup(fonts[appearance.font], "BaseFont").name == "ZapfDingbats" ? appearance.font : FieldAppearance.dingbat
            dingbats = fonts[name].map { (name, $0) }
        }

        var box: CGRect {
            turn % 180 == 0 ? CGRect(origin: .zero, size: rect.size) : CGRect(x: 0, y: 0, width: rect.height, height: rect.width)
        }

        var code: String {
            caption ?? kind.glyph ?? ""
        }

        var round: Bool {
            kind == .radio && code == FieldKind.radio.glyph
        }

        var transform: CGAffineTransform {
            switch turn {
            case 90: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: rect.width, ty: 0)
            case 180: CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: rect.width, ty: rect.height)
            case 270: CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: rect.height)
            default: .identity
            }
        }

        func content() -> CGRect {
            guard width > 0 else { return box }
            if round { return box.insetBy(dx: width, dy: width) }
            return switch edge {
            case "U": CGRect(x: box.minX, y: box.minY + width, width: box.width, height: box.height - width)
            case "B", "I": box.insetBy(dx: width * 2, dy: width * 2)
            default: box.insetBy(dx: width, dy: width)
            }
        }

        var area: CGRect {
            let pad = min(thickness * 2, box.width / 2, box.height / 2)
            return box.insetBy(dx: pad, dy: pad)
        }

        func lineSize(_ text: String) -> CGFloat {
            _fit(text, in: area)
        }

        private func _fit(_ text: String, in area: CGRect) -> CGFloat {
            if appearance.size > 0 { return appearance.size }
            let start = max(area.height, FieldAppearance.least)
            let wide = face.width(text) * start
            var size = wide > area.width && wide > 0 ? start * area.width / wide : start
            while (face.cap - face.descent) * size > area.height, size > FieldAppearance.least {
                size -= start * 0.01
            }
            return max(size, FieldAppearance.least)
        }

        func linesSize(_ text: String) -> CGFloat {
            if appearance.size > 0 { return appearance.size }
            let area = area
            var size = FieldAppearance.standard
            while size > FieldAppearance.least, CGFloat(_wrap(text, width: area.width, size: size).count) * face.lead * size > area.height {
                size -= 0.12
            }
            return max(size, FieldAppearance.least)
        }

        func listSize(_ options: [String], room: CGFloat) -> CGFloat {
            if appearance.size > 0 { return appearance.size }
            let wide = options.map(face.width).max() ?? 0
            let standard = FieldAppearance.standard
            return wide * standard > room && wide > 0 ? max(FieldAppearance.least, standard * room / wide) : standard
        }

        func layout(_ content: Content) -> Layout? {
            switch content {
            case let .line(text): line(text, align: alignment, clip: kind == .combo ? box.insetBy(dx: 2, dy: 1) : box)
            case let .caption(text): line(text, align: 1, clip: box)
            case let .lines(text): lines(text)
            case let .comb(text, cells): comb(text, cells: cells)
            case let .list(options, selected, top): list(options, selected: selected, top: top)
            case .check, .empty: nil
            }
        }

        func line(_ text: String, align: Int, clip: CGRect) -> Layout {
            let area = area
            let size = _fit(text, in: area)
            let x = _x(face.width(text) * size, align: align, in: area)
            return Layout(
                size: size,
                runs: text.isEmpty ? [] : [Run(text: text, at: CGPoint(x: x, y: _middle(area, size: size)))],
                clip: clip
            )
        }

        func lines(_ text: String) -> Layout {
            var area = area
            let size = linesSize(text)
            let lead = face.lead * size
            if lead > area.height { area = area.insetBy(dx: 0, dy: (area.height - lead) / 2) }
            let top = area.maxY - face.ascent * size
            let runs = _wrap(text, width: area.width, size: size).enumerated().compactMap { index, line -> Run? in
                guard !line.isEmpty else { return nil }
                let x = _x(face.width(line) * size, align: alignment, in: area)
                return Run(text: line, at: CGPoint(x: x, y: top - CGFloat(index) * lead))
            }
            return Layout(size: size, runs: runs, clip: box)
        }

        func comb(_ text: String, cells: Int) -> Layout {
            let area = area
            let cell = box.width / CGFloat(cells)
            let size = _fit("W", in: CGRect(x: box.minX, y: area.minY, width: cell, height: area.height).insetBy(dx: 1, dy: 1))
            let glyphs = text.prefix(cells).map(String.init)
            let spare = cells - glyphs.count
            let offset = alignment == 2 ? spare : alignment == 1 ? spare / 2 : 0
            let y = _middle(area, size: size)
            let runs = glyphs.enumerated().map { index, glyph in
                Run(text: glyph, at: CGPoint(x: box.minX + cell * (CGFloat(offset + index) + 0.5) - face.width(glyph) * size / 2, y: y))
            }
            return Layout(size: size, runs: runs, clip: box)
        }

        func list(_ options: [String], selected: Set<Int>, top: Int) -> Layout {
            let inner = width > 0 ? content() : box.insetBy(dx: 1, dy: 1)
            let size = listSize(options, room: inner.width - 2)
            let room = inner.insetBy(dx: 1, dy: 0)
            let line = face.lead * size
            var runs: [Run] = []
            var highlights: [CGRect] = []
            for (row, option) in options.enumerated().dropFirst(top) {
                let y = inner.maxY - CGFloat(row - top + 1) * line
                guard y + line > inner.minY else { break }
                if selected.contains(row) { highlights.append(CGRect(x: inner.minX, y: y, width: inner.width, height: line)) }
                guard !option.isEmpty else { continue }
                let x = _x(face.width(option) * size, align: alignment, in: room)
                runs.append(Run(text: option, at: CGPoint(x: x, y: y - face.descent * size)))
            }
            return Layout(size: size, runs: runs, clip: inner, highlights: highlights)
        }

        func glyph() -> Glyph? {
            let code = code
            let byte = code.utf8.count == 1 ? code.utf8.first : nil
            let glyph = byte.flatMap { FontResource.text($0, base: "ZapfDingbats") } ?? code
            let base = FontResolver.font(named: "ZapfDingbats", size: 12) ?? face.base
            let bounds = CTLineGetBoundsWithOptions(FreeTextLayout.line(glyph, font: base, color: .black), .useGlyphPathBounds)
            guard bounds.width > 0, bounds.height > 0 else { return nil }
            let side = 0.8 * (min(box.width, box.height) - 2)
            let spot = kind == .radio ? CGRect(x: box.midX - side / 2, y: box.midY - side / 2, width: side, height: side) : content()
            let fill: CGFloat = kind == .radio ? 1 : 0.8
            let size = appearance.size > 0 ? appearance.size : 12 * min(spot.width / bounds.width, spot.height / bounds.height) * fill
            let scale = size / 12
            let at = CGPoint(x: spot.midX - bounds.midX * scale, y: spot.midY - bounds.midY * scale)
            return Glyph(glyph: glyph, code: byte, size: size, at: at, font: base.resized(size))
        }

        func draw(_ runs: [Run], size: CGFloat, in context: CGContext) {
            let font = face.system(size)
            let color = appearance.color.platform
            context.textMatrix = .identity
            for run in runs {
                context.textPosition = run.at
                CTLineDraw(FreeTextLayout.line(run.text, font: font, color: color), context)
            }
        }

        func draw(_ mark: Glyph, in context: CGContext) {
            context.textMatrix = .identity
            context.textPosition = mark.at
            CTLineDraw(FreeTextLayout.line(mark.glyph, font: mark.font, color: appearance.color.platform), context)
        }

        private func _x(_ wide: CGFloat, align: Int, in area: CGRect) -> CGFloat {
            align == 1 ? area.midX - wide / 2 : align == 2 ? area.maxX - wide : area.minX
        }

        private func _middle(_ area: CGRect, size: CGFloat) -> CGFloat {
            area.midY - (face.cap + face.descent) * size / 2
        }

        private func _wrap(_ text: String, width limit: CGFloat, size: CGFloat) -> [String] {
            text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).flatMap { paragraph in
                var lines: [String] = []
                var line = ""
                for word in paragraph.split(separator: " ", omittingEmptySubsequences: false).map(String.init) {
                    let joined = line.isEmpty ? word : line + " " + word
                    if face.width(joined) * size <= limit {
                        line = joined
                        continue
                    }
                    if !line.isEmpty { lines.append(line) }
                    line = ""
                    for character in word {
                        let next = line + String(character)
                        if !line.isEmpty, face.width(next) * size > limit {
                            lines.append(line)
                            line = String(character)
                        } else {
                            line = next
                        }
                    }
                }
                return lines + [line]
            }
        }
    }

    private struct Canvas {
        let store: PDFStore
        let source: PDFStore
        private let taken: Set<String>
        private var lines: [String] = []
        private(set) var resources: [String: [String: PDFValue]] = [:]

        init(store: PDFStore, source: PDFStore, taken: Set<String> = []) {
            self.store = store
            self.source = source
            self.taken = taken
        }

        var ops: String {
            lines.joined(separator: "\n")
        }

        mutating func add(_ op: String) {
            lines.append(op)
        }

        mutating func draw(_ content: Content, style: Style) {
            if case .check = content { return check(style) }
            guard let layout = style.layout(content) else { return }
            if case .caption = content { return text(layout, style: style, marked: false) }
            text(layout, style: style, marked: true)
        }

        mutating func frame(_ style: Style) {
            let box = style.box
            let round = style.round
            if let fill = DefaultAppearance.paint(style.background) {
                add(fill)
                if round { _path(CGPath(ellipseIn: box, transform: nil)) } else { add("\(Self._rect(box)) re") }
                add("f")
            }
            guard let stroke = DefaultAppearance.paint(style.border, stroke: true), style.width > 0 else { return }
            let width = style.width
            add(stroke)
            add("\(PDFValue.format(width)) w")
            let line = box.insetBy(dx: width / 2, dy: width / 2)
            if round {
                _path(CGPath(ellipseIn: line, transform: nil))
            } else if style.edge == "U" {
                add("\(Self._xy(CGPoint(x: box.minX, y: line.minY))) m \(Self._xy(CGPoint(x: box.maxX, y: line.minY))) l")
            } else {
                if style.edge == "D" { add(String(decoding: PDFValue.numbers(style.dash).serialized, as: UTF8.self) + " 0 d") }
                add("\(Self._rect(line)) re")
                if let cells = style.cells, cells > 1, !["B", "I"].contains(style.edge) {
                    for cell in 1 ..< cells {
                        let x = box.minX + box.width * CGFloat(cell) / CGFloat(cells)
                        add("\(Self._xy(CGPoint(x: x, y: box.minY))) m \(Self._xy(CGPoint(x: x, y: box.maxY))) l")
                    }
                }
            }
            add("S")
            guard !round, style.edge == "B" || style.edge == "I" else { return }
            let light: [Double] = style.edge == "B" ? [1] : [0.5]
            let shade = DefaultAppearance.paint(style.background) == nil
                ? [0.5] : FieldAppearance._shade(style.background) { max(0, $0 - 0.25) }
            let dark = style.edge == "B" ? shade : [0.75]
            let o = box.insetBy(dx: width, dy: width)
            let i = o.insetBy(dx: width, dy: width)
            for (color, corners) in [
                (light, [(o.minX, o.minY), (o.minX, o.maxY), (o.maxX, o.maxY), (i.maxX, i.maxY), (i.minX, i.maxY), (i.minX, i.minY)]),
                (dark, [(o.maxX, o.maxY), (o.maxX, o.minY), (o.minX, o.minY), (i.minX, i.minY), (i.maxX, i.minY), (i.maxX, i.maxY)])
            ] {
                let path = CGMutablePath()
                path.addLines(between: corners.map { CGPoint(x: $0.0, y: $0.1) })
                path.closeSubpath()
                add(DefaultAppearance.paint(color) ?? "0 g")
                _path(path)
                add("f")
            }
        }

        mutating func text(_ layout: Layout, style: Style, marked: Bool) {
            if marked { add("/Tx BMC") }
            add("q")
            add("\(Self._rect(layout.clip)) re W n")
            for rect in layout.highlights {
                add((DefaultAppearance.paint(FieldAppearance.highlight) ?? "") + " \(Self._rect(rect)) re f")
            }
            if let first = layout.runs.first {
                if style.face.font != nil, let ref = style.face.ref {
                    resources["Font", default: [:]][style.face.name] = store === source ? ref : store.copy(ref, from: source)
                    var appearance = style.appearance
                    var matrix = appearance.matrix ?? .identity
                    matrix.tx = first.at.x
                    matrix.ty = first.at.y
                    appearance.size = layout.size
                    appearance.matrix = matrix
                    add("BT")
                    add(appearance.string)
                    var last = first.at
                    for run in layout.runs {
                        if run.at != last { add("\(PDFValue.format(run.at.x - last.x)) \(PDFValue.format(run.at.y - last.y)) Td") }
                        last = run.at
                        add(String(decoding: PDFValue.string(style.face.encoded(run.text)).serialized, as: UTF8.self) + " Tj")
                    }
                    add("ET")
                } else {
                    // glyphs come from nested form
                    _place(CGRect(origin: .zero, size: style.box.size)) { style.draw(layout.runs, size: layout.size, in: $0) }
                }
            }
            add("Q")
            if marked { add("EMC") }
        }

        mutating func check(_ style: Style) {
            guard let mark = style.glyph() else { return }
            guard let code = mark.code, let font = style.dingbats else {
                return _place(CGRect(origin: .zero, size: style.box.size)) { style.draw(mark, in: $0) }
            }
            resources["Font", default: [:]][font.name] = store === source ? font.ref : store.copy(font.ref, from: source)
            add("BT")
            add("\(String(decoding: PDFValue.name(font.name).serialized, as: UTF8.self)) \(PDFValue.format(mark.size)) Tf")
            add(DefaultAppearance.paint(style.appearance.components) ?? "0 g")
            add("\(Self._xy(mark.at)) Td")
            add(String(decoding: PDFValue.string(Data([code])).serialized, as: UTF8.self) + " Tj")
            add("ET")
        }

        func form(_ size: CGSize) -> PDFValue {
            store.add(.flate(Data(ops.utf8), [
                "Type": .name("XObject"), "Subtype": .name("Form"), "BBox": .rect(CGRect(origin: .zero, size: size)),
                "Resources": .dict(resources.mapValues { .dict($0) })
            ]))
        }

        private mutating func _place(_ rect: CGRect, draw: (CGContext) -> Void) {
            guard let form = Appearance.form(rect, in: store, draw: draw) else { return }
            let name = taken.union(resources["XObject", default: [:]].keys).unused(from: 0) { "Fm\($0)" }
            resources["XObject", default: [:]][name] = form
            add("/\(name) Do")
        }

        private mutating func _path(_ path: CGPath) {
            var parts: [String] = []
            path.applyWithBlock { pointer in
                let element = pointer.pointee
                let p = element.points
                switch element.type {
                case .moveToPoint: parts.append("\(Self._xy(p[0])) m")
                case .addLineToPoint: parts.append("\(Self._xy(p[0])) l")
                case .addCurveToPoint: parts.append("\(Self._xy(p[0])) \(Self._xy(p[1])) \(Self._xy(p[2])) c")
                case .closeSubpath: parts.append("h")
                default: break
                }
            }
            lines += parts
        }

        private static func _xy(_ point: CGPoint) -> String {
            "\(PDFValue.format(point.x)) \(PDFValue.format(point.y))"
        }

        private static func _rect(_ rect: CGRect) -> String {
            [rect.minX, rect.minY, rect.width, rect.height].map { PDFValue.format($0) }.joined(separator: " ")
        }
    }
}

extension FieldAppearance {
    nonisolated static func flag(_ doc: Doc) {
        let store = doc.store
        guard doc.acroForm != nil else { return }
        let lacking = doc.pages.contains { page in
            page.annots.contains { $0.isWidget && $0.isVisible && store.dict($0.dict["AP"])["N"] == nil }
        }
        let flag: PDFValue? = lacking ? .bool(true) : nil
        if store.dict(doc.acroForm)["NeedAppearances"].map(store.resolve) != flag { doc.updateForm { $0["NeedAppearances"] = flag } }
    }
}
