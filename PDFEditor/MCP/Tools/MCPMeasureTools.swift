import Foundation

extension MCPTool {
    static let measure = MCPTool(
        name: "Measure",
        description: """
        Distances, perimeters and areas: Line, PolyLine and Polygon annotations labeled with their value. Always returns the \
        scale, the unit and all measurements. Pass IT with page and L or Vertices to add one.

        R, unit, F and D are for the whole document and update existing measurements. If you do not know the scale, add a distance \
        of known length, then pass its obj and that length as calibrate.
        """,
        input: MCPSchema.object([
            "page": MCPSchema.page,
            "IT": MCPSchema.string("LineDimension = distance (L), PolyLineDimension = perimeter (Vertices), PolygonDimension = area (Vertices)", oneOf: MeasureKind.allCases.map(\.intent)),
            "L": MCPSchema.array(["type": "number"], "[x1 y1 x2 y2]", count: 4),
            "Vertices": MCPSchema.array(["type": "number"], "[x1 y1 x2 y2 ...]"),
            "R": MCPSchema.string("scale, paper = real: 1\" = 10' for inches and feet, 1 = 100 (a ratio) for millimeters and meters"),
            "unit": MCPSchema.string(oneOf: MeasureUnit.allCases.map(\.rawValue)),
            "F": MCPSchema.string("D = decimal, F = fractions (default: as before)", oneOf: ["D", "F"]),
            "D": MCPSchema.integer("denominator of the fractions, e.g. 16 for 1/16"),
            "calibrate": MCPSchema.string("real length of obj, e.g. \"1.0\", in the unit you pass or the current one. Feet and inches can be written 1' 0\""),
            "obj": MCPSchema.integer("for calibrate")
        ])
    ) { document, input in
        let session = try document.editor().session(MeasureSession.self)
        var settings: MeasureFormat?
        if ["R", "unit", "F", "D", "calibrate"].contains(where: input.has) {
            var next = session.format
            if let stored = session.measurements.lazy.compactMap(MeasureArt.format(of:)).first {
                (next.style, next.precision) = (stored.style, stored.precision)
            }
            if let style = try input.string("F") {
                guard ["D", "F"].contains(style) else { throw MCPError("F must be D or F") }
                next.style = style == "F" ? .fractional : .decimal
            }
            if let denominator = try input.int("D") {
                guard MeasureFormat.precisions.contains(denominator) else { throw MCPError("D must be \(MeasureFormat.precisions.lowerBound)-\(MeasureFormat.precisions.upperBound)") }
                next.precision = denominator
            }
            if let unit = try input.choice("unit", MeasureUnit.self) { next.unit = unit }
            if let ratio = try input.string("R") {
                let sides = ratio.split(separator: ratio.contains("=") ? "=" : ":").map { $0.trimmingCharacters(in: .whitespaces) }
                guard sides.count == 2, let scale = next.manualScale(numerator: sides[0], denominator: sides[1]) else {
                    throw MCPError("R must look like 1\" = 10' (\(MeasureUnit.inches.rawValue), \(MeasureUnit.feet.rawValue)) or 1 = 100 (\(MeasureUnit.millimeters.rawValue), \(MeasureUnit.meters.rawValue))")
                }
                next.scale = scale
            }
            if let length = try input.value("calibrate", "a length", { $0.string ?? $0.number.map { String($0) } }) {
                let annot = try document.annot(input.required("obj", "an object number", \.int))
                guard MeasureKind(annot) == .distance, let line = annot.line, line.start != line.end else { throw MCPError("calibrate needs the obj of a LineDimension") }
                guard let inches = next.inches(from: length), inches > 0 else { throw MCPError("calibrate must be a length in \(next.unit.rawValue)") }
                next.scale = .calibrated(points: Double(line.start.distance(to: line.end)), inches: inches, metric: next.unit.isMetric)
            }
            settings = next == session.format ? nil : next
        }
        var addition: (kind: MeasureKind, points: [CGPoint], page: Page)?
        if let intent = try input.string("IT") {
            guard let kind = MeasureKind.allCases.first(where: { $0.intent == intent }) else { throw MCPError("IT must be one of \(MeasureKind.allCases.map(\.intent).joined(separator: ", "))") }
            let (_, page) = try document.page(input)
            let numbers = try (kind == .distance ? input.numbers("L") : input.numbers("Vertices")) ?? []
            let points = [CGPoint](pdf: numbers)
            guard numbers.count.isMultiple(of: 2), points.count >= (kind == .area ? 3 : 2), kind != .distance || numbers.count == 4 && points[0] != points[1] else {
                throw MCPError(kind == .distance ? "LineDimension needs L [x1 y1 x2 y2]" : "\(intent) needs Vertices with at least \(kind == .area ? 3 : 2) points")
            }
            addition = (kind, points, page)
        }
        let before = Set(session.measurements.map(\.num))
        if settings != nil || addition != nil {
            try document.outsideEvents { editor in
                editor.group(addition?.kind.name ?? String(localized: "Measure Settings")) {
                    if let settings { session.change(settings, name: String(localized: "Measure Settings")) }
                    if let addition { editor.perform(addition.kind.name) { session.add(addition.kind, addition.points, to: addition.page) } }
                }
            }
        }
        let added = session.measurements.map(\.num).filter { !before.contains($0) }
        return .json(added.isEmpty ? _measurements(document, session) : _measurements(document, session).merging(["added": .array(added.map(JSON.integer))]))
    }

    @MainActor
    private static func _measurements(_ document: MCPDocument, _ session: MeasureSession) -> JSON {
        [
            "document": .string(document.name),
            "R": .string(session.format.scaleText),
            "unit": .string(session.format.unit.rawValue),
            "measurements": .array(session.measurements.map { annot in
                [
                    "obj": .integer(annot.num),
                    "page": annot.page.flatMap { annot.doc.index(of: $0) }.map { .integer($0) } ?? .null,
                    "IT": .string(annot.intent ?? ""),
                    "Contents": .string(annot.contents ?? "")
                ]
            })
        ]
    }
}
