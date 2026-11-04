import AppKit

@MainActor
enum FieldAppearance {
    private nonisolated static let highlight: [Double] = [0.6, 0.757, 0.855]
    private static let quiet: Set = ["AP", "AS", "M", "F", "Ff", "AA", "TU", "TM", "T", "DV", "P", "NM", "Parent", "Lock", "SV"]
    private static let restyling: Set = ["MK", "DA", "BS", "Border"]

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
        _refresh(field, text: text, restyle: false)
    }

    static func refresh(changedIn doc: Doc, display: (Field) -> String?) {
        for (field, restyle) in _changed(doc) {
            _refresh(field, text: display(field), restyle: restyle)
        }
    }

    static func prepare(_ doc: Doc, display: (Field) -> String?) {
        let store = doc.store
        let all = store.lookup(doc.acroForm, "NeedAppearances") == .bool(true)
        var fields = _changed(doc)
        for field in doc.fields where field.kind != nil {
            if field.widgets.contains(where: { all || store.dict($0.dict["AP"])["N"] == nil }) { fields[field] = fields[field] ?? false }
            guard field.isButton else { continue }
            for widget in field.widgets where widget.state == nil && widget.onState != nil {
                widget.state = field.value?.name == widget.onState ? widget.onState : Field.off
            }
        }
        for (field, restyle) in fields {
            _refresh(field, text: display(field), restyle: restyle)
        }
    }

    static func font(for widget: Annot, text: String) -> NSFont {
        let field = widget.field
        let style = Style(widget, field: field, showing: [text])
        let size = field.kind == .list ? style.listSize : field.flags.contains(.multiline) ? style.linesSize(text) : style.lineSize(text)
        return style.face.system(size)
    }

    static func declaredFont(for widget: Annot) -> NSFont {
        let style = Style(widget, field: widget.field, showing: [])
        return style.face.system(style.appearance.size > 0 ? style.appearance.size : 12)
    }

    static func alignment(of widget: Annot) -> NSTextAlignment {
        [.left, .center, .right][min(max(widget.value("Q").int ?? widget.field.quadding, 0), 2)]
    }

    private static func _changed(_ doc: Doc) -> [Field: Bool] {
        let store = doc.store
        let terminal = Dictionary(doc.fields.map { ($0.num, $0) }) { first, _ in first }
        var out: [Field: Bool] = [:]
        for num in store.touched {
            guard let new = store.object(num)?.dict else { continue }
            let old = store.original(num)?.dict ?? [:]
            let keys = Set(new.keys).union(old.keys).filter { new[$0] != old[$0] }.subtracting(quiet)
            guard !keys.isEmpty else { continue }
            let widget = store.resolve(new["Subtype"]).name == "Widget" ? Annot(num: num, doc: doc) : nil
            guard let field = terminal[num] ?? widget?.field, field.kind != nil else { continue }
            out[field] = out[field] == true || !keys.isDisjoint(with: restyling)
        }
        return out
    }

    private static func _refresh(_ field: Field, text: String?, restyle: Bool) {
        guard let kind = field.kind else { return }
        let store = field.store
        for widget in field.widgets {
            let missing = store.dict(widget.dict["AP"])["N"] == nil
            switch kind {
            case .text, .combo, .list:
                if let form = _form(widget, field: field, kind: kind, text: text, into: store) { widget.setAppearance(form) }
            case .checkbox, .radio:
                guard missing || restyle || widget.onState == nil else { continue }
                let on = widget.onState ?? _onName(widget, field: field)
                guard let checked = _form(widget, field: field, kind: kind, on: true, into: store),
                      let cleared = _form(widget, field: field, kind: kind, on: false, into: store) else { continue }
                widget["AP"] = .dict(["N": .dict([on: checked, Field.off: cleared])])
                if widget.state != on, widget.state != Field.off { widget.state = field.value?.name == on ? on : Field.off }
            case .push:
                guard missing || restyle && store.dict(widget.dict["MK"])["I"] == nil,
                      let form = _form(widget, field: field, kind: kind, into: store) else { continue }
                widget.setAppearance(form)
            case .signature:
                guard missing, let form = _form(widget, field: field, kind: kind, into: store) else { continue }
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
        into store: PDFStore
    ) -> PDFValue? {
        let size = widget.rect.size
        guard size.width > 0, size.height > 0 else { return nil }
        if store === field.store { field.doc.addFont(DefaultAppearance(widget.defaultAppearance ?? field.defaultAppearance).font) }
        let content = _content(widget, field: field, kind: kind, text: text, on: on)
        let style = Style(widget, field: field, showing: content.texts)
        let round = kind == .radio
        var canvas = Canvas(store: store, source: field.store)
        canvas.add("q")
        if style.turn != 0 { canvas.add("\(style.transform.operands) cm") }
        canvas.frame(style, round: round)
        switch content {
        case let .line(text): canvas.text(style.line(text, align: style.alignment), style: style, marked: true)
        case let .caption(text): canvas.text(style.line(text, align: 1), style: style, marked: false)
        case let .lines(text): canvas.text(style.lines(text), style: style, marked: true)
        case let .comb(text, cells): canvas.text(style.comb(text, cells: cells), style: style, marked: true)
        case let .list(options, selected, top): canvas.text(style.list(options, selected: selected, top: top), style: style, marked: true)
        case .check: canvas.check(style, round: round)
        case .empty: break
        }
        canvas.add("Q")
        return canvas.form(size)
    }

    private static func _content(_ widget: Annot, field: Field, kind: FieldKind, text: String?, on: Bool) -> Content {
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
            if flags.contains(.multiline) { return .lines(shown) }
            if flags.contains(.comb), flags.isDisjoint(with: [.password, .fileSelect]), let cells = field.maxLength, cells > 0 {
                return .comb(shown, cells)
            }
            return .line(shown)
        case .push:
            return .caption(widget.store.lookup(widget.dict["MK"], "CA").text ?? "")
        case .checkbox, .radio:
            return on ? .check : .empty
        case .signature:
            return .empty
        }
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

    private struct Face {
        let name: String
        let ref: PDFValue?
        let font: ContentFont?
        let codes: [Character: UInt8]
        let base: NSFont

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

        func system(_ size: CGFloat) -> NSFont {
            NSFont(descriptor: base.fontDescriptor, size: size) ?? base
        }
    }

    private struct Style {
        let rect: CGRect
        let turn: Int
        let background: [Double]
        let border: [Double]
        let width: CGFloat
        let edge: String
        let dash: [CGFloat]
        let appearance: DefaultAppearance
        let alignment: Int
        let caption: String?
        let face: Face

        init(_ widget: Annot, field: Field, showing texts: [String]) {
            let store = widget.store
            let mk = store.dict(widget.dict["MK"])
            rect = widget.rect
            turn = ((store.resolve(mk["R"]).int ?? 0) / 90 * 90 % 360 + 360) % 360
            background = store.resolve(mk["BG"]).numbers ?? []
            border = store.resolve(mk["BC"]).numbers ?? []
            width = DefaultAppearance.paint(border) == nil ? 0 : widget.borderWidth
            edge = store.resolve(store.dict(widget.dict["BS"])["S"]).name ?? "S"
            dash = widget.dash
            appearance = DefaultAppearance(widget.defaultAppearance ?? field.defaultAppearance)
            alignment = widget.value("Q").int ?? field.quadding
            caption = store.resolve(mk["CA"]).text
            face = Face(appearance, field: field, showing: texts)
        }

        var box: CGRect {
            turn % 180 == 0 ? CGRect(origin: .zero, size: rect.size) : CGRect(x: 0, y: 0, width: rect.height, height: rect.width)
        }

        var transform: CGAffineTransform {
            switch turn {
            case 90: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: rect.width, ty: 0)
            case 180: CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: rect.width, ty: rect.height)
            case 270: CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: rect.height)
            default: .identity
            }
        }

        func content(round: Bool = false) -> CGRect {
            guard width > 0 else { return box }
            if round { return box.insetBy(dx: width, dy: width) }
            return switch edge {
            case "U": CGRect(x: box.minX, y: box.minY + width, width: box.width, height: box.height - width)
            case "B", "I": box.insetBy(dx: width * 2, dy: width * 2)
            default: box.insetBy(dx: width, dy: width)
            }
        }

        var listSize: CGFloat {
            appearance.size > 0 ? appearance.size : 12
        }

        func lineSize(_ text: String) -> CGFloat {
            if appearance.size > 0 { return appearance.size }
            let size = max(4, min(12, box.height - 4))
            let wide = face.width(text) * size
            let room = content().insetBy(dx: 2, dy: 2).width
            return wide > room && wide > 0 ? max(4, size * room / wide) : size
        }

        func linesSize(_ text: String) -> CGFloat {
            if appearance.size > 0 { return appearance.size }
            let area = content().insetBy(dx: 2, dy: 2)
            var size: CGFloat = 12
            while size > 4, CGFloat(_wrap(text, width: area.width, size: size).count) * face.lead * size > area.height {
                size -= 0.5
            }
            return size
        }

        func line(_ text: String, align: Int) -> Layout {
            let inner = content()
            let size = lineSize(text)
            let area = inner.insetBy(dx: 2, dy: 0)
            let wide = face.width(text) * size
            let x = align == 1 ? area.midX - wide / 2 : align == 2 ? area.maxX - wide : area.minX
            return Layout(
                size: size,
                runs: text.isEmpty ? [] : [Run(text: text, at: CGPoint(x: x, y: _middle(inner, size: size)))],
                clip: inner
            )
        }

        func lines(_ text: String) -> Layout {
            let inner = content()
            let area = inner.insetBy(dx: 2, dy: 2)
            let size = linesSize(text)
            let top = area.maxY - face.ascent * size
            let runs = _wrap(text, width: area.width, size: size).enumerated().compactMap { index, line -> Run? in
                guard !line.isEmpty else { return nil }
                let wide = face.width(line) * size
                let x = alignment == 1 ? area.midX - wide / 2 : alignment == 2 ? area.maxX - wide : area.minX
                return Run(text: line, at: CGPoint(x: x, y: top - CGFloat(index) * face.lead * size))
            }
            return Layout(size: size, runs: runs, clip: inner)
        }

        func comb(_ text: String, cells: Int) -> Layout {
            let inner = content()
            let size = appearance.size > 0 ? appearance.size : max(4, min(12, box.height - 4))
            let cell = box.width / CGFloat(cells)
            let y = _middle(inner, size: size)
            let runs = text.prefix(cells).enumerated().map { index, character in
                let glyph = String(character)
                return Run(text: glyph, at: CGPoint(x: box.minX + cell * (CGFloat(index) + 0.5) - face.width(glyph) * size / 2, y: y))
            }
            return Layout(size: size, runs: runs, clip: inner)
        }

        func list(_ options: [String], selected: Set<Int>, top: Int) -> Layout {
            let inner = content().insetBy(dx: 1, dy: 1)
            let size = listSize
            let line = ceil(face.lead * size)
            var runs: [Run] = []
            var highlights: [CGRect] = []
            for (row, option) in options.enumerated().dropFirst(top) {
                let y = inner.maxY - CGFloat(row - top + 1) * line
                guard y + line > inner.minY else { break }
                if selected.contains(row) { highlights.append(CGRect(x: inner.minX, y: y, width: inner.width, height: line)) }
                if !option.isEmpty { runs.append(Run(text: option, at: CGPoint(x: inner.minX + 1, y: y - face.descent * size))) }
            }
            return Layout(size: size, runs: runs, clip: inner, highlights: highlights)
        }

        func draw(_ runs: [Run], size: CGFloat, in context: CGContext) {
            let font = face.system(size)
            let color = NSColor(cgColor: appearance.color) ?? .black
            context.textMatrix = .identity
            for run in runs {
                context.textPosition = run.at
                CTLineDraw(FreeTextLayout.line(run.text, font: font, color: color), context)
            }
        }

        func check(in context: CGContext, round: Bool) {
            let inner = content(round: round)
            let code = caption ?? (round ? "l" : "4")
            let glyph = code.utf8.count == 1 ? code.utf8.first.flatMap { FontResource.text($0, base: "ZapfDingbats") } ?? code : code
            let base = FontResolver.font(named: "ZapfDingbats", size: 12) ?? face.base
            let color = NSColor(cgColor: appearance.color) ?? .black
            let bounds = CTLineGetBoundsWithOptions(FreeTextLayout.line(glyph, font: base, color: color), .useGlyphPathBounds)
            guard bounds.width > 0, bounds.height > 0 else { return }
            let size = appearance.size > 0 ? appearance.size : 12 * min(inner.width / bounds.width, inner.height / bounds.height) * 0.8
            let scale = size / 12
            context.textMatrix = .identity
            context.textPosition = CGPoint(x: inner.midX - bounds.midX * scale, y: inner.midY - bounds.midY * scale)
            CTLineDraw(FreeTextLayout.line(glyph, font: NSFont(descriptor: base.fontDescriptor, size: size) ?? base, color: color), context)
        }

        private func _middle(_ inner: CGRect, size: CGFloat) -> CGFloat {
            inner.midY - (face.ascent + face.descent) * size / 2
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
        private var ops: [String] = []
        private var resources: [String: [String: PDFValue]] = [:]

        init(store: PDFStore, source: PDFStore) {
            self.store = store
            self.source = source
        }

        mutating func add(_ op: String) {
            ops.append(op)
        }

        mutating func frame(_ style: Style, round: Bool) {
            let box = style.box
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
            }
            add("S")
            guard !round, style.edge == "B" || style.edge == "I" else { return }
            let light: [Double] = style.edge == "B" ? [1] : [0.5]
            let half = style.background.map { $0 * 0.5 }
            let shade = DefaultAppearance.paint(half) == nil ? [0.5] : half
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

        mutating func check(_ style: Style, round: Bool) {
            _place(CGRect(origin: .zero, size: style.box.size)) { style.check(in: $0, round: round) }
        }

        func form(_ size: CGSize) -> PDFValue {
            store.add(.flate(Data(ops.joined(separator: "\n").utf8), [
                "Type": .name("XObject"), "Subtype": .name("Form"), "BBox": .rect(CGRect(origin: .zero, size: size)),
                "Resources": .dict(resources.mapValues { .dict($0) })
            ]))
        }

        private mutating func _place(_ rect: CGRect, draw: (CGContext) -> Void) {
            guard let form = Appearance.form(rect, in: store, draw: draw) else { return }
            let name = "Fm\(resources["XObject"]?.count ?? 0)"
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
            ops += parts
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
