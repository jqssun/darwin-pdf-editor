import PDFKit

struct MCPAnnotKind: Sendable {
    static func ends(_ numbers: [Double]?) throws -> (CGPoint, CGPoint) {
        guard let numbers, numbers.count == 4 else { throw MCPError("L must be [x1 y1 x2 y2]") }
        return (CGPoint(x: numbers[0], y: numbers[1]), CGPoint(x: numbers[2], y: numbers[3]))
    }

    let subtype: String
    let about: String
    var common = MCPAnnotKind.common
    var keys: [MCPKey] = []
    var extra: [String: JSON] = [:]
    var required: [String] = []
    let create: @MainActor @Sendable (MCPInput, Page, DocumentEditor) throws -> [Markup.Change]
    var set: @MainActor @Sendable ([MCPKey], MCPInput, Annot) throws -> Void = { try MCPAnnotKind.set($0, $1, $2) }

    static let common = [
        MCPKey("Rect", .rect, ""),
        MCPKey("Contents", .text, ""),
        MCPKey("F", .flags(.annot), "flags: \(MCPFlags.annot.list)"),
        MCPKey("C", .color, ""),
        MCPKey("CA", .number, "opacity, 0-1"),
        MCPKey("BM", .name(["Normal", "Multiply"]), ""),
        MCPKey("OC", .ref, "layer from OCProperties")
    ]

    static let shared = common.filter { ["F", "C", "CA", "BM", "OC"].contains($0.name) } + markup.filter { ["T", "Subj"].contains($0.name) }
        + [interior("the shape, text box or line endings"), opacity]

    static let filled: Set = ["Square", "Circle", "Polygon", "PolyLine", "Line", "FreeText"]

    static func interior(_ part: String) -> MCPKey {
        MCPKey("IC", .color, "fill of \(part), [] for none")
    }

    static let opacity = MCPKey("ca", .number, "opacity of the fill, separate from CA")

    static let border = border([("S", "solid"), ("D", "dashed")], about: "")

    static func border(_ styles: [(name: String, word: String)], about: String) -> MCPKey {
        MCPKey("BS", .dict([
            MCPKey("W", .number, "width, 0 for none"),
            MCPKey("S", .name(styles.map(\.name)), styles.map { "\($0.name) \($0.word)" }.joined(separator: ", ")),
            MCPKey("D", .numbers(nil), "dashes for style D, e.g. [1, 1]")
        ]), about)
    }

    static func effect(_ about: String) -> MCPKey {
        MCPKey("BE", .dict([
            MCPKey("S", .name(["S", "C"]), "S none, C cloudy"),
            MCPKey("I", .number, "cloud size 0-2, default 2")
        ]), about)
    }

    static let cloud = effect("cloudy border. The bumps are cut off at Rect, a Polygon shows them better")

    static let inset = MCPKey("RD", .numbers(4), "margins [left top right bottom] between Rect and the shape")

    static let markup = [
        MCPKey("T", .text, "author, defaults to the name in the app's settings"),
        MCPKey("Subj", .text, ""),
        MCPKey("IRT", .ref, "annotation to reply to, on the same page"),
        MCPKey("RT", .name(["R", "Group"]), "R = reply (default), Group = grouped with IRT"),
        MCPKey("Popup", .dict([
            MCPKey("Rect", .rect, ""),
            MCPKey("Open", .boolean, "")
        ]), "")
    ]

    static let location = MCPSchema.array(["type": "number"], "[x y], only for new ones. To move one pass Rect", count: 2)

    var allKeys: [MCPKey] {
        common + (Annot.markups.contains(subtype) ? Self.markup : []) + keys
    }

    static func only(_ names: Set<String>) -> [MCPKey] {
        common.filter { names.contains($0.name) }
    }
}

extension MCPUpsert where Object == [Annot] {
    static func annotation(_ kind: MCPAnnotKind) -> MCPUpsert {
        let added = String(localized: "Add Annotation")
        return MCPUpsert(
            name: kind.subtype,
            about: kind.about,
            noun: "\(kind.subtype) annotations",
            added: added,
            changed: String(localized: "Change Properties"),
            keys: kind.allKeys,
            extra: kind.extra,
            required: kind.required,
            find: { document, num, _ in try [document.annot(num, subtype: kind.subtype)] },
            create: { input, page, editor in
                let changes = try kind.create(input, page, editor)
                for change in changes {
                    editor.replace(change.old, with: [change.new], on: change.page, name: added)
                }
                return changes.isEmpty ? nil : changes.map(\.new)
            },
            set: { keys, input, annots in
                for annot in annots {
                    try kind.set(keys, input, annot)
                }
            },
            describe: { document, annots in annots.map(document.describe) }
        )
    }
}

extension MCPTool {
    static func annotation(_ kind: MCPAnnotKind) -> MCPTool {
        upsert(MCPUpsert.annotation(kind))
    }
}

extension MCPAnnotKind {
    @MainActor
    static func set(_ keys: [MCPKey], _ input: MCPInput, _ annot: Annot) throws {
        var input = input
        if let changes = input.values["F"], changes.object != nil, let raw = MCPFlags.annot.value(changes, current: annot.value("F").int ?? 0) {
            input = MCPInput(values: input.values.merging(["F": .integer(raw)]) { $1 })
        }
        let ink = try keys.contains { $0.name == "InkList" } ? strokes(input) : nil
        let fills = filled.contains(annot.subtype)
        let special = ["InkList", "BE", "Popup"] + (fills ? ["IC", "ca"] : [])
        try keys.filter { !special.contains($0.name) && !$0.isDict }.apply(input, to: { key, value in
            let numbers = value?.numbers ?? []
            switch key {
            case "Rect" where annot.page != nil:
                if let rect = value?.rect { AnnotationShape(annot).apply(to: annot, bounds: rect) }
            case "L":
                AnnotationShape(annot).apply(to: annot, line: try ends(numbers))
            case "Vertices":
                annot.vertices = try vertices(numbers, closed: annot.subtype == "Polygon")
            case "QuadPoints":
                _ = try quads(numbers)
                annot[key] = value
                annot.rect = CGRect(bounding: annot.quads.flatMap(\.points))
            default:
                annot[key] = value
            }
        }, in: annot.store)
        if MeasureArt.isMeasurement(annot), let key = ["CP", "CO"].first(where: { input.values[$0] != nil }) {
            throw MCPError("\(key) cannot be set on a measurement")
        }
        if let irt = input.values["IRT"]?.int, Annot(num: irt, doc: annot.doc).page != annot.page {
            throw MCPError("IRT \(irt) is not on this page")
        }
        for key in keys where key.isDict && !special.contains(key.name) {
            if let json = input.values[key.name] { try key.merge(json, into: annot) }
        }
        if fills, ["IC", "ca"].contains(where: { input.values[$0] != nil }) { try _fill(input, annot) }
        if let ink { annot.strokes = ink.map { $0.map { InkPoint(point: $0, width: annot.borderWidth) } } }
        if keys.contains(where: { $0.name == "BE" }), let json = input.values["BE"] { try _effect(json, annot) }
        let geometry = ["BS", "BE", "Vertices", "L", "LL", "LLE", "LLO"].contains { input.values[$0] != nil }
        let caption = ["Cap", "CP", "CO", "Contents"].contains { input.values[$0] != nil }
        if geometry, MeasureArt.isMeasurement(annot) {
            MeasureArt.remeasure(annot)
        } else if geometry, let kind = ToolKind(annot), kind.isVertex || kind.hasCloud {
            annot.refit(kind, width: annot.borderWidth)
        } else if geometry || caption, annot.subtype == "Line", !MeasureArt.isMeasurement(annot), let (start, end) = annot.line, let frame = AnnotationArt.lineFrame(annot) {
            annot.rect = ShapeTool.lineRect(start, end, width: annot.borderWidth).union(frame)
        }
        if keys.contains(where: { $0.name == "Popup" }), let json = input.values["Popup"] {
            guard !json.isNull else { throw MCPError("use Annots to delete the popup") }
            guard let popup = annot.popup else { throw MCPError("annotation \(annot.num) has no popup") }
            for (key, value) in try markup.first { $0.name == "Popup" }?.value(json, in: annot.store)?.dict ?? [:] { popup[key] = value }
        }
    }

    @MainActor
    private static func _fill(_ input: MCPInput, _ annot: Annot) throws {
        let color = input.values["IC"] == nil ? annot.fill : try input.color("IC").flatMap { $0.visible ? $0 : nil }
        let alpha = try input.number("ca") ?? annot.fill?.a ?? annot.stroke?.a ?? 1
        guard (0 ... 1).contains(alpha) else { throw MCPError("ca must be 0-1") }
        if color == nil, input.has("ca") { throw MCPError("annotation \(annot.num) has no fill, so ca cannot be set") }
        annot.fill = color?.with(alpha: alpha)
    }

    @MainActor
    private static func _effect(_ json: JSON, _ annot: Annot) throws {
        guard ToolKind(annot)?.hasCloud == true else { throw MCPError("BE is only for Square, Circle and Polygon") }
        let entries = try effect("").value(json, in: annot.store)?.dict ?? [:]
        if let intensity = entries["I"]?.number, !(0 ... 2).contains(intensity) { throw MCPError("BE I must be 0-2") }
        let cloudy = entries["S"].map { $0.name == "C" } ?? (!json.isNull && annot.cloud != nil)
        annot.clouded(cloudy ? entries["I"]?.number ?? annot.cloud ?? Cloud.intensity : nil)
    }

    @MainActor
    static func settings(_ kind: ToolKind, _ input: MCPInput) throws -> ToolParams {
        var params = AnnotationsSettings.shared[kind]
        if let color = try input.color("C") { params.color = color }
        if let fill = try input.color("IC") { params.fill = fill }
        let border = try input.value("BS", "a border style dictionary", \.object)
        if let width = border?["W"]?.number { params.width = width }
        if let dash = border?["D"]?.numbers { params.border = BorderStyle(dash: dash.map { CGFloat($0) }) }
        return params
    }

    @MainActor
    static var author: String {
        AnnotationsSettings.shared.author
    }

    static func spot(_ input: MCPInput) throws -> CGPoint {
        if let rect = try input.rect("Rect") { return CGPoint(x: rect.midX, y: rect.midY) }
        guard let point = try input.point("point") else { throw MCPError("pass point or Rect") }
        return point
    }

    @MainActor
    static func lines(_ input: MCPInput, on page: Page, editor: DocumentEditor) throws -> [(lines: [CGRect], turn: Int)]? {
        if let text = try input.string("text") {
            guard let index = page.index else { return [] }
            return editor.matches(text, on: index).map { (lines: $0.lineRects(at: index), turn: $0.turn(at: index)) }
        }
        guard let numbers = try input.numbers("QuadPoints") else { return nil }
        let quads = try quads(numbers)
        return [(lines: quads.map(\.bounds), turn: _turn(quads[0]))]
    }

    static func quads(_ numbers: [Double]) throws -> [Quad] {
        guard !numbers.isEmpty, numbers.count.isMultiple(of: 8) else { throw MCPError("QuadPoints needs 8 numbers per quad") }
        return [Quad](pdf: numbers)
    }

    static func vertices(_ numbers: [Double], closed: Bool) throws -> [CGPoint] {
        guard numbers.count >= (closed ? 6 : 4), numbers.count.isMultiple(of: 2) else {
            throw MCPError("Vertices must be [x1 y1 x2 y2 ...], at least \(closed ? 3 : 2) points")
        }
        return [CGPoint](pdf: numbers)
    }

    private static func _turn(_ quad: Quad) -> Int {
        [0, 90, 180, 270].first { Quad(quad.bounds, turn: $0).points[0].distance(to: quad.points[0]) < 0.5 } ?? 0
    }

    static func strokes(_ input: MCPInput) throws -> [[CGPoint]]? {
        try input.value("InkList", "an array of paths, each [x1 y1 x2 y2 ...]") { json in
            let paths = json.array?.compactMap { path in path.numbers.flatMap { $0.count >= 2 && $0.count.isMultiple(of: 2) ? $0 : nil } }
            return paths?.isEmpty == false && paths?.count == json.array?.count ? paths?.map { [CGPoint](pdf: $0) } : nil
        }
    }
}

extension DocumentEditor {
    func matches(_ string: String, on index: Int) -> [PDFSelection] {
        textPage(at: index)?.find(string) ?? []
    }
}

extension MCPAnnotKind {
    static let square = MCPAnnotKind(
        subtype: "Square",
        about: "Rectangle.",
        keys: [
            cloud,
            interior("the rectangle"),
            opacity,
            border,
            inset
        ],
        required: ["Rect"]
    ) { input, page, _ in
        try [Markup.Change(page: page, new: shape(.rect, input, in: page.doc))]
    }

    @MainActor
    static func shape(_ shape: ShapeKind, _ input: MCPInput, in doc: Doc) throws -> Annot {
        guard let rect = try input.rect("Rect") else { throw MCPError("Rect is missing") }
        let params = try settings(shape.params, input)
        return ShapeTool.make(shape, from: rect.origin, to: CGPoint(x: rect.maxX, y: rect.maxY), params: params, in: doc, author: author)
    }
}
