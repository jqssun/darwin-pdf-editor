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
    let invisible: Bool
    let marks: [OpKey]

    var flow: CGFloat {
        vertical ? angle - .pi / 2 : angle
    }

    var end: CGPoint {
        CGPoint(x: origin.x + cos(flow) * advance, y: origin.y + sin(flow) * advance)
    }

    func frame(_ back: CGAffineTransform) -> CGRect {
        quad.reduce(CGRect.null) { $0.union(CGRect(origin: $1.applying(back), size: .zero)) }
    }
}

extension CGRect {
    var corners: [CGPoint] {
        [CGPoint(x: minX, y: minY), CGPoint(x: maxX, y: minY), CGPoint(x: maxX, y: maxY), CGPoint(x: minX, y: maxY)]
    }
}

struct ContentImage {
    let key: OpKey
    let name: String
    let ctm: CGAffineTransform
    let ref: PDFValue
    let isMask: Bool

    var frame: CGRect {
        CGRect(x: 0, y: 0, width: 1, height: 1).applying(ctm)
    }
}

struct ContentPaint {
    enum Kind { case path, shading, inlineImage }
    let kind: Kind
    let ops: [OpKey]
    let bounds: CGRect
    let clips: Bool
    let ctm: CGAffineTransform
}

final class PageContent {
    struct Stream {
        let data: Data
        let ops: [ContentOp]
        let resources: [String: PDFValue]
        let form: PDFValue?
    }

    private struct State {
        var ctm = CGAffineTransform.identity
        var fill = CGColor(gray: 0, alpha: 1)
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

    let reader: PDFFileReader
    let page: [String: PDFValue]
    let mediaBox: CGRect
    let cropBox: CGRect
    let rotation: Int
    private(set) var streams: [[Int]: Stream] = [:]
    private(set) var glyphs: [ContentGlyph] = []
    private(set) var images: [ContentImage] = []
    private(set) var paints: [ContentPaint] = []
    private(set) var actualTexts: Set<OpKey> = []
    private var fonts: [String: ContentFont] = [:]
    private var state = State()
    private var stack: [State] = []
    private var tm = CGAffineTransform.identity
    private var tlm = CGAffineTransform.identity
    private var path: [OpKey] = []
    private var pathBounds = CGRect.null
    private var current = CGPoint.zero
    private var clipping = false
    private var marks: [(op: OpKey, actual: String?, first: Int)] = []
    private var drawing: Set<Int> = []

    convenience init(data: Data) throws {
        let reader = try PDFFileReader(data: data)
        guard let page = reader.pages.first else { throw PDFFileReader.Unsupported() }
        try self.init(reader: reader, page: page)
    }

    init(reader: PDFFileReader, page: [String: PDFValue]) throws {
        self.reader = reader
        self.page = page
        mediaBox = Self.rect(reader.resolve(page["MediaBox"])) ?? CGRect(x: 0, y: 0, width: 612, height: 792)
        cropBox = Self.rect(reader.resolve(page["CropBox"]))?.intersection(mediaBox) ?? mediaBox
        rotation = ((reader.resolve(page["Rotate"]).int ?? 0) % 360 + 360) % 360
        let contents = reader.resolve(page["Contents"])
        var data = Data()
        for part in contents.array ?? [contents] where part != .null {
            try data.append(reader.decoded(part))
            data.append(0x0A)
        }
        state.clip = mediaBox
        try _run(Stream(data: data, ops: ContentStream.ops(data), resources: reader.dict(page["Resources"]), form: nil), usage: [])
    }

    func bytes(_ key: OpKey) -> Data {
        guard let stream = streams[key.usage], stream.ops.indices.contains(key.op) else { return Data() }
        let range = stream.ops[key.op].range
        return stream.data.subdata(in: stream.data.startIndex + range.lowerBound ..< stream.data.startIndex + range.upperBound)
    }

    static func rect(_ value: PDFValue) -> CGRect? {
        guard let box = value.numbers, box.count == 4 else { return nil }
        return CGRect(x: min(box[0], box[2]), y: min(box[1], box[3]), width: abs(box[2] - box[0]), height: abs(box[3] - box[1]))
    }

    private func _run(_ stream: Stream, usage: [Int]) throws {
        streams[usage] = stream
        let depth = stack.count
        for (index, op) in stream.ops.enumerated() {
            let key = OpKey(usage: usage, op: index)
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
                if properties == nil, let name = op.operands.last?.name {
                    properties = reader.dict(reader.dict(stream.resources["Properties"])[name])
                }
                let actual = properties?["ActualText"].flatMap { reader.resolve($0).text }
                if actual != nil { actualTexts.insert(key) }
                marks.append((key, actual, glyphs.count))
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
            state.ctm = Self.matrix(numbers).concatenating(state.ctm)
        case "w":
            state.lineWidth = numbers.first ?? 1
        case "gs":
            guard let name = op.operands.first?.name else { return }
            let dict = reader.dict(reader.dict(resources["ExtGState"])[name])
            if let width = reader.resolve(dict["LW"]).number { state.lineWidth = width }
            if let font = reader.resolve(dict["Font"]).array, font.count == 2 {
                state.font = try _font(font[0], key: "gs:\(name)")
                state.size = reader.resolve(font[1]).number ?? state.size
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

    private func _components(_ space: String, resources: [String: PDFValue]) -> Int {
        switch space {
        case "DeviceGray", "CalGray", "G": return 1
        case "DeviceRGB", "CalRGB", "RGB": return 3
        case "DeviceCMYK", "CMYK": return 4
        default:
            let value = reader.resolve(reader.dict(resources["ColorSpace"])[space])
            guard let array = value.array, let family = array.first?.name else { return 0 }
            switch family {
            case "ICCBased": return reader.resolve(array.count > 1 ? array[1] : nil)["N"]?.int ?? 3
            case "CalRGB", "Lab": return 3
            case "CalGray": return 1
            default: return 0
            }
        }
    }

    private func _fill(_ numbers: [Double]) {
        switch numbers.count {
        case 1: state.fill = CGColor(gray: numbers[0], alpha: 1)
        case 3: state.fill = CGColor(srgbRed: numbers[0], green: numbers[1], blue: numbers[2], alpha: 1)
        case 4:
            let black = 1 - numbers[3]
            state.fill = CGColor(
                srgbRed: (1 - numbers[0]) * black,
                green: (1 - numbers[1]) * black,
                blue: (1 - numbers[2]) * black,
                alpha: 1
            )
        default: return
        }
        state.fillComponents = numbers.count
    }

    private func _path(_ op: ContentOp, key: OpKey) {
        let numbers = op.operands.compactMap(\.number)
        var points: [CGPoint] = []
        var end = current
        switch op.name {
        case "m", "l":
            guard numbers.count == 2 else { return }
            end = CGPoint(x: numbers[0], y: numbers[1])
            points = [end]
        case "re":
            guard numbers.count == 4 else { return }
            let rect = CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3])
            end = rect.origin
            points = [
                rect.origin,
                CGPoint(x: rect.maxX, y: rect.maxY),
                CGPoint(x: rect.minX, y: rect.maxY),
                CGPoint(x: rect.maxX, y: rect.minY)
            ]
        case "c", "v", "y":
            let pairs = stride(from: 0, to: numbers.count - 1, by: 2).map { CGPoint(x: numbers[$0], y: numbers[$0 + 1]) }
            guard pairs.count == (op.name == "c" ? 3 : 2) else { return }
            let controls = switch op.name {
            case "c": pairs
            case "v": [current] + pairs
            default: [pairs[0], pairs[1], pairs[1]]
            }
            end = controls[2]
            points = Self.curveExtremes(from: current, controls[0], controls[1], controls[2])
        case "h":
            path.append(key)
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
        for point in points {
            pathBounds = pathBounds.union(CGRect(origin: point.applying(state.ctm), size: .zero))
        }
    }

    private func _paint(_ op: ContentOp, key: OpKey) {
        defer {
            path = []
            pathBounds = .null
            clipping = false
        }
        if clipping, !pathBounds.isNull { state.clip = state.clip.intersection(pathBounds) }
        guard op.name != "n", !pathBounds.isNull else { return }
        let stroke = ["S", "s", "B", "B*", "b", "b*"].contains(op.name)
        let grow = stroke ? state.lineWidth * max(hypot(state.ctm.a, state.ctm.b), hypot(state.ctm.c, state.ctm.d)) / 2 : 0
        paints.append(ContentPaint(
            kind: .path,
            ops: path + [key],
            bounds: pathBounds.insetBy(dx: -grow, dy: -grow),
            clips: clipping,
            ctm: state.ctm
        ))
    }

    static func curveExtremes(from p0: CGPoint, _ p1: CGPoint, _ p2: CGPoint, _ p3: CGPoint) -> [CGPoint] {
        var ts: [CGFloat] = [1]
        for axis in [\CGPoint.x, \CGPoint.y] {
            let a = -p0[keyPath: axis] + 3 * p1[keyPath: axis] - 3 * p2[keyPath: axis] + p3[keyPath: axis]
            let b = 2 * (p0[keyPath: axis] - 2 * p1[keyPath: axis] + p2[keyPath: axis])
            let c = p1[keyPath: axis] - p0[keyPath: axis]
            if abs(a) < 1e-9 {
                if abs(b) > 1e-9 { ts.append(-c / b) }
            } else {
                let disc = b * b - 4 * a * c
                if disc >= 0 {
                    ts += [(-b + disc.squareRoot()) / (2 * a), (-b - disc.squareRoot()) / (2 * a)]
                }
            }
        }
        return ts.filter { $0 > 0 && $0 <= 1 }.map { t in
            let u = 1 - t
            let x = u * u * u * p0.x + 3 * u * u * t * p1.x + 3 * u * t * t * p2.x + t * t * t * p3.x
            let y = u * u * u * p0.y + 3 * u * u * t * p1.y + 3 * u * t * t * p2.y + t * t * t * p3.y
            return CGPoint(x: x, y: y)
        }
    }

    private func _draw(_ op: ContentOp, key: OpKey, resources: [String: PDFValue]) throws {
        guard let name = op.operands.first?.name, let ref = reader.dict(resources["XObject"])[name] else { return }
        let object = reader.resolve(ref)
        switch object["Subtype"]?.name {
        case "Image":
            let isMask = reader.resolve(object["ImageMask"]) == .bool(true)
            images.append(ContentImage(key: key, name: name, ctm: state.ctm, ref: ref, isMask: isMask))
        case "Form":
            let id = if case let .ref(num, _) = ref { num } else { -1 }
            guard !drawing.contains(id), key.usage.count < 8, let dict = object.dict else { return }
            drawing.insert(id)
            defer { drawing.remove(id) }
            let saved = state
            let savedStack = stack
            if let matrix = reader.resolve(dict["Matrix"]).numbers, matrix.count == 6 {
                state.ctm = Self.matrix(matrix).concatenating(state.ctm)
            }
            if let box = Self.rect(reader.resolve(dict["BBox"])) { state.clip = state.clip.intersection(box.applying(state.ctm)) }
            let data = try reader.decoded(object)
            let own = reader.dict(dict["Resources"])
            try _run(
                Stream(data: data, ops: ContentStream.ops(data), resources: own.isEmpty ? resources : own, form: ref),
                usage: key.usage + [key.op]
            )
            state = saved
            stack = savedStack
        default:
            break
        }
    }

    private func _font(_ ref: PDFValue, key: String) throws -> ContentFont {
        if let font = fonts[key] { return font }
        let font = try ContentFont(reader.dict(ref), reader: reader)
        fonts[key] = font
        return font
    }

    static func matrix(_ numbers: [Double]) -> CGAffineTransform {
        CGAffineTransform(a: numbers[0], b: numbers[1], c: numbers[2], d: numbers[3], tx: numbers[4], ty: numbers[5])
    }

    private func _text(_ op: ContentOp, key: OpKey, resources: [String: PDFValue]) throws {
        let numbers = op.operands.compactMap(\.number)
        switch op.name {
        case "BT":
            tm = .identity
            tlm = .identity
        case "Td" where numbers.count == 2, "TD" where numbers.count == 2:
            if op.name == "TD" { state.leading = -numbers[1] }
            tlm = CGAffineTransform(translationX: numbers[0], y: numbers[1]).concatenating(tlm)
            tm = tlm
        case "Tm" where numbers.count == 6:
            tlm = Self.matrix(numbers)
            tm = tlm
        case "T*":
            _nextLine()
        case "Tc": state.charSpacing = numbers.first ?? 0
        case "Tw": state.wordSpacing = numbers.first ?? 0
        case "Tz": state.scale = (numbers.first ?? 100) / 100
        case "TL": state.leading = numbers.first ?? 0
        case "Tr": state.render = Int(numbers.first ?? 0)
        case "Ts": state.rise = numbers.first ?? 0
        case "Tf":
            guard let name = op.operands.first?.name, let ref = reader.dict(resources["Font"])[name] else { return }
            let id = if case let .ref(num, _) = ref { "\(num)" } else { "\(name)@\(key.usage)" }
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
            let bounds = quad.dropFirst().reduce(CGRect(origin: quad[0], size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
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
                color: state.fill,
                adjust: state.size == 0 ? -shift.advance * 1000 : -(shift.advance * 1000 + 1000 * spacing / state.size),
                invisible: state.render == 3 || state.render == 7,
                marks: marked
            ))
            tm = (font.vertical
                ? CGAffineTransform(translationX: 0, y: shift.advance * state.size + spacing)
                : CGAffineTransform(translationX: (width * state.size + spacing) * state.scale, y: 0)).concatenating(tm)
        }
    }
}
