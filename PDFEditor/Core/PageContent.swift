import CoreGraphics
import Foundation

struct OpKey: Hashable {
    let usage: [Int]
    let op: Int
}

struct GlyphKey: Hashable {
    let op: OpKey
    let element: Int
    let offset: Int
}

struct ContentGlyph {
    let key: GlyphKey
    let length: Int
    var text: String
    var quad: [CGPoint]
    var bounds: CGRect
    let origin: CGPoint
    let advance: CGFloat
    let size: CGFloat
    let angle: CGFloat
    let skew: CGFloat
    var vertical: Bool
    let font: ContentFont
    let color: CGColor
    let adjust: Double
    let render: Int
    let marks: [OpKey]

    var invisible: Bool {
        render == 3 || render == 7
    }

    var flow: CGFloat {
        vertical ? angle - .pi / 2 : angle
    }

    var end: CGPoint {
        CGPoint(x: origin.x + cos(flow) * advance, y: origin.y + sin(flow) * advance)
    }

    func frame(_ back: CGAffineTransform) -> CGRect {
        CGRect(bounding: quad.map { $0.applying(back) })
    }
}

struct ContentImage {
    let key: OpKey
    let name: String
    let ctm: CGAffineTransform
    let ref: PDFValue
    let isMask: Bool
    let pixels: CGSize
    let fill: CGColor
    let oc: [PDFValue]
    let mcid: Int?

    var frame: CGRect {
        CGRect(x: 0, y: 0, width: 1, height: 1).applying(ctm)
    }

    var mask: CGColor? {
        isMask ? fill : nil
    }

    var dpi: CGFloat {
        let across = hypot(ctm.a, ctm.b), down = hypot(ctm.c, ctm.d)
        guard across > 0, down > 0 else { return 0 }
        return max(pixels.width / across, pixels.height / down) * 72
    }
}

struct ContentPaint {
    enum Kind { case path, shading, inlineImage }
    let kind: Kind
    let ops: [OpKey]
    let bounds: CGRect
    let clips: Bool
    let ctm: CGAffineTransform
    var parts: [(ops: [OpKey], bounds: CGRect)] = []
}

final class PageContent {
    struct Stream {
        let data: Data
        let ops: [ContentOp]
        let resources: [String: PDFValue]
    }

    private struct _Mark {
        let op: OpKey
        let actual: String?
        let first: Int
        let oc: PDFValue?
        let mcid: Int?
    }

    struct State {
        var ctm = CGAffineTransform.identity
        var fill = CGColor(gray: 0, alpha: 1)
        var fillAlpha = 1.0
        var fillComponents = 1
        var charSpacing = 0.0
        var wordSpacing = 0.0
        var scale = 1.0
        var leading = 0.0
        var font: ContentFont?
        var size = 0.0
        var render = 0
        var rise = 0.0
        var lineWidth = 1.0
        var clip = CGRect.infinite
    }

    struct Spot {
        let state: State
        let tm: CGAffineTransform
        let tlm: CGAffineTransform
        let text: Bool
    }

    private static let spotted: Set = ["Tj", "TJ", "'", "\"", "Do", "BDC", "BMC", "EMC"]

    let store: PDFObjects
    let page: [String: PDFValue]
    let num: Int?
    let mediaBox: CGRect
    let cropBox: CGRect
    let rotation: Int
    private(set) var streams: [[Int]: Stream] = [:]
    private(set) var glyphs: [ContentGlyph] = []
    private(set) var images: [ContentImage] = []
    private(set) var paints: [ContentPaint] = []
    private(set) var actualTexts: Set<OpKey> = []
    private(set) var mcids: Set<Int> = []
    private(set) var spots: [OpKey: Spot] = [:]
    private var fonts: [String: ContentFont] = [:]
    private var state = State()
    private var stack: [State] = []
    private var tm = CGAffineTransform.identity
    private var tlm = CGAffineTransform.identity
    private var text = false
    private var path: [OpKey] = []
    private var parts: [(ops: [OpKey], bounds: CGRect)] = []
    private var shape = CGMutablePath()
    private var current = CGPoint.zero
    private var clipping = false
    private var marks: [_Mark] = []
    private var drawing: Set<Int> = []

    convenience init(data: Data) throws {
        let store = try PDFStore(data: data)
        guard let (dict, num) = Doc.firstPage(of: store, { ($0.portable, $0.num) }) else { throw PDFFileReader.Unsupported() }
        try self.init(store: store, page: dict, num: num)
    }

    convenience init(page: Page) throws {
        try self.init(store: page.store, page: page.portable, num: page.num)
    }

    init(store: PDFObjects, page: [String: PDFValue], num: Int?) throws {
        self.store = store
        self.page = page
        self.num = num
        mediaBox = store.resolve(page["MediaBox"]).rect ?? Page.letter
        cropBox = Page.crop(store.resolve(page["CropBox"]).rect, in: mediaBox)
        rotation = Page.quarter(store.resolve(page["Rotate"]).int ?? 0)
        let data = try Self.data(of: page["Contents"], in: store)
        state.clip = mediaBox
        try _run(Stream(data: data, ops: ContentStream.ops(data), resources: store.dict(page["Resources"])), usage: [])
    }

    static func data(of contents: PDFValue?, in store: PDFObjects) throws -> Data {
        let contents = store.resolve(contents)
        var data = Data()
        for part in contents.array ?? [contents] where part != .null {
            try data.append(store.decoded(part))
            data.append(0x0A)
        }
        return data
    }

    func bytes(_ key: OpKey) -> Data {
        guard let stream = streams[key.usage], stream.ops.indices.contains(key.op) else { return Data() }
        let range = stream.ops[key.op].range
        return stream.data.subdata(in: stream.data.startIndex + range.lowerBound ..< stream.data.startIndex + range.upperBound)
    }

    private func _run(_ stream: Stream, usage: [Int]) throws {
        streams[usage] = stream
        let depth = stack.count
        for (index, op) in stream.ops.enumerated() {
            let key = OpKey(usage: usage, op: index)
            if Self.spotted.contains(op.name) { spots[key] = Spot(state: state, tm: tm, tlm: tlm, text: text) }
            switch op.name {
            case "BT", "ET", "Td", "TD", "Tm", "T*", "Tc", "Tw", "Tz", "TL", "Tf", "Tr", "Ts", "Tj", "TJ", "'", "\"":
                try _text(op, key: key, resources: stream.resources)
            case "m", "l", "c", "v", "y", "h", "re", "S", "s", "f", "F", "f*", "B", "B*", "b", "b*", "n", "W", "W*":
                _path(op, key: key)
            case "Do":
                try _draw(op, key: key, resources: stream.resources)
            case "BI":
                paints.append(ContentPaint(
                    kind: .inlineImage,
                    ops: [key],
                    bounds: CGRect(x: 0, y: 0, width: 1, height: 1).applying(state.ctm),
                    clips: false,
                    ctm: state.ctm
                ))
            case "sh":
                paints.append(ContentPaint(kind: .shading, ops: [key], bounds: state.clip, clips: false, ctm: state.ctm))
            case "BDC", "BMC":
                var properties = op.operands.last?.dict
                var named: PDFValue?
                if properties == nil, op.name == "BDC", let name = op.operands.last?.name {
                    named = store.dict(stream.resources["Properties"])[name]
                    properties = store.dict(named)
                }
                let actual = properties?["ActualText"].flatMap { store.resolve($0).text }
                if actual != nil { actualTexts.insert(key) }
                let mcid = properties.flatMap { store.resolve($0["MCID"]).int }
                if key.usage.isEmpty, let mcid { mcids.insert(mcid) }
                marks.append(_Mark(
                    op: key,
                    actual: actual,
                    first: glyphs.count,
                    oc: op.operands.first?.name == "OC" ? named : nil,
                    mcid: mcid
                ))
            case "EMC":
                if let mark = marks.popLast(), let actual = mark.actual, mark.first < glyphs.count {
                    glyphs[mark.first].text = actual
                    for index in mark.first + 1 ..< glyphs.count {
                        glyphs[index].text = ""
                    }
                }
            default:
                try _state(op, resources: stream.resources)
            }
        }
        stack.removeLast(max(0, stack.count - depth))
    }

    private func _state(_ op: ContentOp, resources: [String: PDFValue]) throws {
        let numbers = op.operands.compactMap(\.number)
        switch op.name {
        case "q":
            stack.append(state)
        case "Q":
            if let last = stack.popLast() { state = last }
        case "cm" where numbers.count == 6:
            state.ctm = (CGAffineTransform(pdf: numbers) ?? .identity).concatenating(state.ctm)
        case "w":
            state.lineWidth = numbers.first ?? 1
        case "gs":
            guard let name = op.operands.first?.name else { return }
            let dict = store.dict(store.dict(resources["ExtGState"])[name])
            if let width = store.resolve(dict["LW"]).number { state.lineWidth = width }
            if let alpha = store.resolve(dict["ca"]).number { state.fillAlpha = alpha }
            if let font = store.resolve(dict["Font"]).array, font.count == 2 {
                state.font = try _font(font[0], key: "gs:\(name)")
                state.size = store.resolve(font[1]).number ?? state.size
            }
        case "g", "rg", "k":
            _fill(numbers)
        case "cs":
            let count = _components(op.operands.first?.name ?? "DeviceGray", resources: resources)
            state.fillComponents = count
            _fill(count == 4 ? [0, 0, 0, 1] : Array(repeating: 0, count: count))
        case "sc", "scn":
            if numbers.count == state.fillComponents { _fill(numbers) }
        default:
            break
        }
    }

    func components(_ space: PDFValue?) -> Int {
        let space = store.resolve(space)
        switch space.name {
        case "DeviceGray", "CalGray", "G": return 1
        case "DeviceRGB", "CalRGB", "RGB": return 3
        case "DeviceCMYK", "CMYK": return 4
        default:
            guard let array = space.array, let family = store.resolve(array.first).name else { return 0 }
            switch family {
            case "ICCBased":
                let count = store.resolve(array.count > 1 ? array[1] : nil)["N"]?.int ?? 3
                return [1, 3, 4].contains(count) ? count : 0
            case "CalRGB", "Lab": return 3
            case "CalGray": return 1
            default: return 0
            }
        }
    }

    private func _components(_ space: String, resources: [String: PDFValue]) -> Int {
        let known = components(.name(space))
        return known > 0 ? known : components(store.dict(resources["ColorSpace"])[space])
    }

    private func _fill(_ numbers: [Double]) {
        switch numbers.count {
        case 1: state.fill = CGColor(gray: numbers[0], alpha: 1)
        case 3: state.fill = CGColor(srgbRed: numbers[0], green: numbers[1], blue: numbers[2], alpha: 1)
        case 4: state.fill = CGColor(genericCMYKCyan: numbers[0], magenta: numbers[1], yellow: numbers[2], black: numbers[3], alpha: 1)
        default: return
        }
        state.fillComponents = numbers.count
    }

    private func _path(_ op: ContentOp, key: OpKey) {
        let numbers = op.operands.compactMap(\.number)
        let ctm = state.ctm
        var end = current
        switch op.name {
        case "m", "l":
            guard numbers.count == 2 else { return }
            end = CGPoint(x: numbers[0], y: numbers[1])
            if op.name == "m" {
                shape.move(to: end, transform: ctm)
                parts.append(([], CGRect(origin: end.applying(ctm), size: .zero)))
            } else {
                _continue(ctm)
                shape.addLine(to: end, transform: ctm)
            }
            _extend(key, [end], ctm)
        case "re":
            guard numbers.count == 4 else { return }
            let rect = CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3])
            end = rect.origin
            shape.addRect(rect, transform: ctm)
            parts.append(([], rect.applying(ctm)))
            _extend(key, [], ctm)
        case "c", "v", "y":
            let pairs = stride(from: 0, to: numbers.count - 1, by: 2).map { CGPoint(x: numbers[$0], y: numbers[$0 + 1]) }
            guard pairs.count == (op.name == "c" ? 3 : 2) else { return }
            let controls = switch op.name {
            case "c": pairs
            case "v": [current] + pairs
            default: [pairs[0], pairs[1], pairs[1]]
            }
            end = controls[2]
            _continue(ctm)
            shape.addCurve(to: end, control1: controls[0], control2: controls[1], transform: ctm)
            _extend(key, controls, ctm)
        case "h":
            path.append(key)
            _extend(key, [], ctm)
            return
        case "W", "W*":
            clipping = true
            path.append(key)
            return
        default:
            _paint(op, key: key)
            return
        }
        current = end
        path.append(key)
    }

    private func _continue(_ ctm: CGAffineTransform) {
        if shape.isEmpty { shape.move(to: current, transform: ctm) }
    }

    private func _extend(_ key: OpKey, _ points: [CGPoint], _ ctm: CGAffineTransform) {
        if parts.isEmpty { parts.append(([], CGRect(origin: current.applying(ctm), size: .zero))) }
        parts[parts.count - 1].ops.append(key)
        for point in points {
            parts[parts.count - 1].bounds = parts[parts.count - 1].bounds.union(CGRect(origin: point.applying(ctm), size: .zero))
        }
    }

    private func _paint(_ op: ContentOp, key: OpKey) {
        defer {
            path = []
            parts = []
            shape = CGMutablePath()
            clipping = false
        }
        let bounds = shape.boundingBoxOfPath
        if clipping, !bounds.isNull { state.clip = state.clip.intersection(bounds) }
        guard op.name != "n", !bounds.isNull else { return }
        let stroke = ["S", "s", "B", "B*", "b", "b*"].contains(op.name)
        let grow = stroke ? state.lineWidth * max(hypot(state.ctm.a, state.ctm.b), hypot(state.ctm.c, state.ctm.d)) / 2 : 0
        paints.append(ContentPaint(
            kind: .path,
            ops: path + [key],
            bounds: bounds.insetBy(dx: -grow, dy: -grow),
            clips: clipping,
            ctm: state.ctm,
            parts: parts.map { ($0.ops, $0.bounds.insetBy(dx: -grow, dy: -grow)) }
        ))
    }

    private func _draw(_ op: ContentOp, key: OpKey, resources: [String: PDFValue]) throws {
        guard let name = op.operands.first?.name, let ref = store.dict(resources["XObject"])[name] else { return }
        let object = store.resolve(ref)
        switch object["Subtype"]?.name {
        case "Image":
            let isMask = store.resolve(object["ImageMask"]) == .bool(true)
            let pixels = CGSize(width: store.resolve(object["Width"]).int ?? 0, height: store.resolve(object["Height"]).int ?? 0)
            images.append(ContentImage(
                key: key,
                name: name,
                ctm: state.ctm,
                ref: ref,
                isMask: isMask,
                pixels: pixels,
                fill: state.fill,
                oc: marks.compactMap(\.oc),
                mcid: marks.last { $0.mcid != nil }?.mcid
            ))
        case "Form":
            let id = ref.ref ?? -1
            guard !drawing.contains(id), key.usage.count < 8, let dict = object.dict else { return }
            drawing.insert(id)
            defer { drawing.remove(id) }
            let saved = state
            let savedStack = stack
            let savedText = text
            text = false
            if let matrix = store.resolve(dict["Matrix"]).matrix {
                state.ctm = matrix.concatenating(state.ctm)
            }
            if let box = store.resolve(dict["BBox"]).rect { state.clip = state.clip.intersection(box.applying(state.ctm)) }
            let data = try store.decoded(object)
            let own = store.dict(dict["Resources"])
            try _run(
                Stream(data: data, ops: ContentStream.ops(data), resources: own.isEmpty ? resources : own),
                usage: key.usage + [key.op]
            )
            state = saved
            stack = savedStack
            text = savedText
        default:
            break
        }
    }

    private func _font(_ ref: PDFValue, key: String) throws -> ContentFont {
        if let font = fonts[key] { return font }
        let font = try ContentFont(store.dict(ref), store: store)
        fonts[key] = font
        return font
    }

    private func _text(_ op: ContentOp, key: OpKey, resources: [String: PDFValue]) throws {
        let numbers = op.operands.compactMap(\.number)
        switch op.name {
        case "BT":
            tm = .identity
            tlm = .identity
            text = true
        case "ET":
            text = false
        case "Td" where numbers.count == 2, "TD" where numbers.count == 2:
            if op.name == "TD" { state.leading = -numbers[1] }
            tlm = CGAffineTransform(translationX: numbers[0], y: numbers[1]).concatenating(tlm)
            tm = tlm
        case "Tm" where numbers.count == 6:
            tlm = CGAffineTransform(pdf: numbers) ?? .identity
            tm = tlm
        case "T*":
            _nextLine()
        case "Tc": state.charSpacing = numbers.first ?? 0
        case "Tw": state.wordSpacing = numbers.first ?? 0
        case "Tz": state.scale = (numbers.first ?? 100) / 100
        case "TL": state.leading = numbers.first ?? 0
        case "Tr": state.render = numbers.first.flatMap { Int(exactly: $0.rounded(.towardZero)) } ?? 0
        case "Ts": state.rise = numbers.first ?? 0
        case "Tf":
            guard let name = op.operands.first?.name, let ref = store.dict(resources["Font"])[name] else { return }
            let id = ref.ref.map(String.init) ?? "\(name)@\(key.usage)"
            state.font = try _font(ref, key: id)
            state.size = numbers.first ?? 0
        case "Tj":
            if let data = op.operands.first?.data { _show(data, key: key, element: 0) }
        case "'", "\"":
            if op.name == "\"", numbers.count >= 2 {
                state.wordSpacing = numbers[0]
                state.charSpacing = numbers[1]
            }
            _nextLine()
            if let data = op.operands.last?.data { _show(data, key: key, element: 0) }
        case "TJ":
            for (index, item) in (op.operands.first?.array ?? []).enumerated() {
                if let data = item.data {
                    _show(data, key: key, element: index)
                } else if let shift = item.number {
                    let step = -shift / 1000 * state.size
                    tm = (state.font?.vertical == true ? CGAffineTransform(translationX: 0, y: step) : CGAffineTransform(
                        translationX: step * state.scale,
                        y: 0
                    ))
                    .concatenating(tm)
                }
            }
        default:
            break
        }
    }

    private func _nextLine() {
        tlm = CGAffineTransform(translationX: 0, y: -state.leading).concatenating(tlm)
        tm = tlm
    }

    private func _show(_ data: Data, key: OpKey, element: Int) {
        guard let font = state.font else { return }
        let marked = marks.filter { actualTexts.contains($0.op) }.map(\.op)
        for code in font.codes(data) {
            let width = font.width(code.value)
            let spacing = state.charSpacing + (code.length == 1 && code.value == 32 ? state.wordSpacing : 0)
            let shift = font.vertical ? font.displacement(code.value) : (advance: width, vx: 0, vy: 0)
            let trm = CGAffineTransform(translationX: -shift.vx, y: -shift.vy)
                .concatenating(CGAffineTransform(a: state.size * state.scale, b: 0, c: 0, d: state.size, tx: 0, ty: state.rise))
                .concatenating(tm).concatenating(state.ctm)
            let box = font.vertical
                ? CGRect(x: 0, y: shift.vy + shift.advance, width: width, height: -shift.advance)
                : CGRect(x: 0, y: font.descent / 1000, width: width, height: (font.ascent - font.descent) / 1000)
            let quad = box.corners.map { $0.applying(trm) }
            let bounds = CGRect(bounding: quad)
            let angle = atan2(trm.b, trm.a)
            let up = CGPoint(x: trm.c, y: trm.d).applying(CGAffineTransform(rotationAngle: -angle))
            glyphs.append(ContentGlyph(
                key: GlyphKey(op: key, element: element, offset: code.offset),
                length: code.length,
                text: font.text(code.value),
                quad: quad,
                bounds: bounds,
                origin: CGPoint(x: shift.vx, y: shift.vy).applying(trm),
                advance: font.vertical ? -shift.advance * hypot(trm.c, trm.d) : width * hypot(trm.a, trm.b),
                size: hypot(trm.c, trm.d),
                angle: angle,
                skew: abs(up.y) > 1e-6 ? up.x / up.y : 0,
                vertical: font.vertical,
                font: font,
                color: state.fill.copy(alpha: state.fillAlpha) ?? state.fill,
                adjust: state.size == 0 ? -shift.advance * 1000 : -(shift.advance * 1000 + 1000 * spacing / state.size),
                render: state.render,
                marks: marked
            ))
            tm = (font.vertical
                ? CGAffineTransform(translationX: 0, y: shift.advance * state.size + spacing)
                : CGAffineTransform(translationX: (width * state.size + spacing) * state.scale, y: 0)).concatenating(tm)
        }
    }
}
